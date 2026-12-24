"""Touch QA: touchscreen functionality tests on each emulated phone, driven by the lab and measured by the page.

Every gesture is sent by the lab and carries a source label (the lab's own ground truth):
  os-input/adb      Android's `input` command: events injected through InputManager (Android flags them as injected)
  os-input/driver   Linux touchscreen events written with `sendevent` into the emulator's virtual touchscreen
                    (path written by this file's fixed, documented formulas: "model-generated")
  replay/driver     a recorded human gesture from the research dataset, scaled to the pad and written the same way
None of them is a person. The page only reports what it saw; the lab compares that with what it sent.

Plans are a pure function of the seed (recorded in the results), so any run can be repeated with --touchqa-seed.
The gesture formulas and parameter ranges below are fixed in code. Nothing here reads the human-vs-generated
comparison (Tests/TouchQA/compare.py) or tunes any parameter toward human statistics.
"""
import hashlib
import json
import math
import os
import random
import statistics
import time
import zlib

SITE = "http://127.0.0.1:8765"
LOCAL = "http://localhost:8765"

# Each phone's own accessibility and display settings (Settings > Accessibility > touch & hold delay; font size).
DEVICE_CONFIG = {
    "samsung": {"font_scale": 1.1, "long_press_timeout": 500},
    "pixel": {"font_scale": 1.0, "long_press_timeout": 400},
    "xiaomi": {"font_scale": 1.3, "long_press_timeout": 1000},
    "vivo": {"font_scale": 0.9, "long_press_timeout": 600},
    "device5": {"font_scale": 1.15, "long_press_timeout": 1500},
}
SHUFFLED = ["targets", "longpress", "fling", "hswipe", "typing", "nav", "pad", "pinch"]


def device_seed(base, device_id):
    return zlib.crc32(("%s/%s" % (base, device_id)).encode()) & 0x7FFFFFFF


def min_jerk(t):
    return 10 * t ** 3 - 15 * t ** 4 + 6 * t ** 5


def model_path(spec):
    """A specified test movement in pad fractions: minimum-jerk timing along a straight line bent by `bend`
    (a fixed textbook motion profile, not fitted to anyone's data). Returns [(t_ms, fx, fy)]."""
    (x0, y0), (x1, y1), ms, step, bend = spec["from"], spec["to"], spec["ms"], spec["step_ms"], spec["bend"]
    n = max(2, int(ms / step))
    dx, dy = x1 - x0, y1 - y0
    nx, ny = -dy, dx
    out = []
    for k in range(n + 1):
        u = k / n
        s = min_jerk(u)
        b = bend * math.sin(math.pi * s)
        out.append((round(u * ms, 1), x0 + dx * s + nx * b, y0 + dy * s + ny * b))
    return out


def plan(seed, profile_id, human_swipes):
    """The whole test plan for one phone. Same seed -> same plan."""
    rnd = random.Random(seed)
    order = SHUFFLED[:]
    rnd.shuffle(order)
    order.append("flingstudy")   # fixed place: a measurement of many flings, not part of the shuffled tasks
    order += ["dragdrop", "interrupt", "longscroll", "soak", "offline"]   # fixed places, after the tasks that existed before them
    order.append("rotate")   # last: the page reflows when the screen turns
    cfg = DEVICE_CONFIG.get(profile_id, {"font_scale": 1.0, "long_press_timeout": 500})
    P = {"seed": seed, "order": order, "config": cfg}
    # targets: 8 sizes (48 CSS px = Android's recommended minimum, down to 10 px), placed apart from each other
    sizes = [48, 40, 32, 24, 20, 16, 12, 10]
    rnd.shuffle(sizes)
    spots = []
    while len(spots) < len(sizes):
        p = (round(rnd.uniform(.15, .85), 3), round(rnd.uniform(.22, .88), 3))
        if all(abs(p[0] - q[0]) > .18 or abs(p[1] - q[1]) > .1 for q in spots):
            spots.append(p)
    targets = [[x, y, s] for (x, y), s in zip(spots, sizes)]
    taps = []
    for k, t in enumerate(targets):
        src = rnd.choice(["os-input/adb", "os-input/driver"])
        if k < 3:   # a deliberate near miss first: must NOT activate the target, then the tap that should
            ang = rnd.uniform(0, 2 * math.pi)
            off = t[2] / 2 + 10
            taps.append({"target": k, "dx": round(off * math.cos(ang), 1), "dy": round(off * math.sin(ang), 1), "expect_click": False, "source": src})
        taps.append({"target": k, "dx": 0, "dy": 0, "expect_click": True, "source": src})
    P["targets"] = {"targets": targets, "taps": taps}
    lpt = cfg["long_press_timeout"]
    holds = [{"ms": 120, "expect_menu": False}, {"ms": max(lpt - 250, 150), "expect_menu": False},
             {"ms": lpt + 600, "expect_menu": True}, {"ms": lpt + 1200, "expect_menu": True}]
    for h in holds:
        h["source"] = rnd.choice(["os-input/adb", "os-input/driver"])
    rnd.shuffle(holds)
    P["longpress"] = {"holds": holds, "long_press_timeout": lpt}
    fl = [{"kind": "drag", "dist": round(rnd.uniform(.22, .35), 3), "ms": rnd.randint(700, 1000), "dir": 1} for _ in range(2)]
    fl += [{"kind": "fling", "dist": round(rnd.uniform(.3, .45), 3), "ms": rnd.randint(60, 140), "dir": 1} for _ in range(3)]
    for f in fl:
        f["source"] = "os-input/adb"
    fl += [{"kind": "fling", "dist": round(rnd.uniform(.3, .45), 3), "ms": rnd.randint(60, 140), "dir": 1, "source": "os-input/driver"} for _ in range(2)]
    rnd.shuffle(fl)
    fl.append({"kind": "fling", "dist": .35, "ms": 100, "dir": -1, "source": "os-input/adb"})
    P["fling"] = {"gestures": fl}
    sw = []
    for k in range(6):
        d = rnd.choice([-1, 1])
        css = rnd.randint(15, 35) if k == 2 else rnd.randint(80, 220)   # one below the page's 50 px threshold
        sw.append({"dx_css": d * css, "ms": rnd.randint(150, 450), "y": round(rnd.uniform(.3, .7), 3), "source": rnd.choice(["os-input/adb", "os-input/driver"])})
    P["hswipe"] = {"swipes": sw}
    P["typing"] = {"steps": [["text", "tesr"], ["del", 1], ["text", "t case"]], "expect": "test case"}
    P["nav"] = {"steps": ["go", "go", "back", "back"], "expect": [0, 1, 2, 1, 0]}
    pads = []
    for k in range(2):
        a = (round(rnd.uniform(.15, .35), 3), round(rnd.uniform(.25, .75), 3))
        b = (round(rnd.uniform(.65, .85), 3), round(rnd.uniform(.25, .75), 3))
        spec = {"from": a, "to": b, "ms": rnd.randint(300, 700), "step_ms": rnd.choice([8, 12, 16]), "bend": round(rnd.uniform(-.25, .25), 3)}
        pads.append({"id": "model-%d" % k, "source": "os-input/driver", "spec": spec, "repeat": 2})
    pads.append({"id": "adb-line", "source": "os-input/adb", "spec": {"from": (.2, .4), "to": (.8, .6), "ms": 400}, "repeat": 2})
    for k, h in enumerate(human_swipes[:3]):
        pads.append({"id": "replay-%d" % k, "source": "replay/driver", "human": h, "repeat": 1})
    P["pad"] = {"paths": pads}
    P["rotate"] = {"taps_before": 3, "taps_after": 1}
    # two fingers around the box's centre: radius from r0 to r1 (share of the narrower side), angle from a0 to a1 degrees
    pinches = [{"name": "pinch out", "r0": .12, "r1": round(rnd.uniform(.2, .26), 3), "a0": rnd.randint(-30, 30), "turn": 0},
               {"name": "pinch in", "r0": .25, "r1": round(rnd.uniform(.12, .16), 3), "a0": rnd.randint(-30, 30), "turn": 0},
               {"name": "rotate", "r0": .18, "r1": .18, "a0": rnd.randint(-30, 30), "turn": rnd.choice([-1, 1]) * rnd.randint(30, 60)}]
    for q in pinches:
        q["ms"] = rnd.randint(400, 800)
        q["source"] = "os-input/driver (two fingers)"
    rnd.shuffle(pinches)
    P["pinch"] = {"gestures": pinches}
    # fling study: 10 flings by each input source, alternately up and down so the list never reaches an end.
    # Drawn last, so every other task's plan is the same as before this study existed.
    st = []
    for k in range(20):
        st.append({"kind": "fling", "dist": round(rnd.uniform(.3, .45), 3), "ms": rnd.randint(60, 140), "dir": 1 if k % 2 == 0 else -1,
                   "source": "os-input/adb" if (k // 2) % 2 == 0 else "os-input/driver"})
    P["flingstudy"] = {"gestures": st, "wait_s": 2.6}
    # The tasks below are drawn after everything above, so the earlier tasks' plans stay exactly as they were.
    src = ["os-input/driver", "os-input/adb"]
    drags = []
    for k in range(6):
        a = (round(rnd.uniform(.2, .8), 3), round(rnd.uniform(.25, .45), 3))
        b = (round(rnd.uniform(.2, .8), 3), round(rnd.uniform(.65, .85), 3))
        if k % 2:
            a, b = b, a
        drags.append({"from": a, "to": b, "grab": [rnd.randint(-18, 18), rnd.randint(-18, 18)], "ms": rnd.randint(450, 900),
                      "bend": round(rnd.uniform(-.2, .2), 3), "source": src[(k // 2) % 2] if k < 4 else src[k % 2]})
    P["dragdrop"] = {"drags": drags}
    kinds = ["remove", "shift", "cover", "busy"]
    rnd.shuffle(kinds)
    P["interrupt"] = {"items": [{"kind": kd, "hold_ms": rnd.randint(900, 1200), "source": src[k % 2]} for k, kd in enumerate(kinds)]}
    P["longscroll"] = {"max_flings": 40, "dist": .45, "ms": 90, "source": "os-input/driver"}
    soak_s = int(os.environ.get("TOUCHQA_SOAK_S", "90"))
    P["soak"] = {"seconds": soak_s, "targets": [[.25, .3, 48], [.75, .3, 48], [.25, .7, 48], [.75, .7, 48]],
                 "taps": [{"target": rnd.randrange(4), "dx": rnd.randint(-10, 10), "dy": rnd.randint(-10, 10), "source": src[k % 2]} for k in range(soak_s * 2)]}
    P["offline"] = {}
    P["hash"] = hashlib.sha256(json.dumps({k: v for k, v in P.items() if k != "seed"}, sort_keys=True, default=str).encode()).hexdigest()[:16]
    return P


def human_swipes(sessions):
    """Swipe gestures from the human research dataset (read only). Each keeps its session id and its own points."""
    out = []
    for s in sessions:
        vw, vh = (s.get("env") or {}).get("viewport") or [0, 0]
        for g in s.get("gestures") or []:
            pts = [p for p in g.get("pts") or [] if p[1] or p[2]]
            if g.get("task") == "swipes" and len(pts) >= 4 and vw:
                out.append({"session": s.get("id"), "pts": [[p[0], p[1], p[2]] for p in pts]})
    return out


# ---------------- measuring

def pctl(v, q):
    if not v:
        return None
    v = sorted(v)
    return round(v[min(len(v) - 1, int(q * (len(v) - 1) + .5))], 1)


def interp(path, t):
    """path [(t, x, y)] sorted by t; position at time t."""
    if t <= path[0][0]:
        return path[0][1:]
    for (ta, xa, ya), (tb, xb, yb) in zip(path, path[1:]):
        if ta <= t <= tb:
            u = 0 if tb == ta else (t - ta) / (tb - ta)
            return xa + (xb - xa) * u, ya + (yb - ya) * u
    return path[-1][1:]


def seg_dist(p, a, b):
    ax, ay = a; bx, by = b; px, py = p
    dx, dy = bx - ax, by - ay
    L = dx * dx + dy * dy
    u = 0 if L == 0 else max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / L))
    return math.hypot(px - (ax + u * dx), py - (ay + u * dy))


def fidelity(spec_css, seen):
    """spec_css [(t, x, y)] what the lab meant to draw; seen [(t, x, y)] what the page recorded. CSS px and ms."""
    if not seen:
        return {"registered": False}
    line = [p[1:] for p in spec_css]
    spatial = [min(seg_dist(p[1:], a, b) for a, b in zip(line, line[1:])) for p in seen] if len(line) > 1 else [0]
    T = max(1e-6, spec_css[-1][0]); D = max(1e-6, seen[-1][0])
    timed = [math.hypot(p[1] - q[0], p[2] - q[1]) for p in seen for q in [interp(spec_css, p[0] * T / D)]]
    gaps = [b[0] - a[0] for a, b in zip(seen, seen[1:]) if b[0] > a[0]]
    sgaps = [b[0] - a[0] for a, b in zip(spec_css, spec_css[1:])]
    return {"registered": True, "points_seen": len(seen), "points_specified": len(spec_css),
            "start_error_px": round(math.hypot(seen[0][1] - spec_css[0][1], seen[0][2] - spec_css[0][2]), 1),
            "end_error_px": round(math.hypot(seen[-1][1] - spec_css[-1][1], seen[-1][2] - spec_css[-1][2]), 1),
            "path_dev_mean_px": round(statistics.mean(spatial), 2), "path_dev_max_px": round(max(spatial), 1),
            "shape_error_mean_px": round(statistics.mean(timed), 2),
            "duration_specified_ms": round(T, 1), "duration_seen_ms": round(D, 1), "duration_ratio": round(D / T, 3),
            "sample_gap_specified_ms": pctl(sgaps, .5), "sample_gap_seen_ms": pctl(gaps, .5),
            # a stall: the longest wait between two samples, beyond the longest wait the lab specified
            "largest_gap_seen_ms": round(max(gaps), 1) if gaps else None, "stall_ms": round(max(0.0, (max(gaps) if gaps else 0) - (max(sgaps) if sgaps else 0)), 1)}


def path_between(a, b):
    """Mean distance between two recorded paths at the same relative time (repeatability)."""
    if not a or not b:
        return None
    Ta, Tb = max(1e-6, a[-1][0]), max(1e-6, b[-1][0])
    d = [math.hypot(p[1] - q[0], p[2] - q[1]) for p in a for q in [interp(b, p[0] * Tb / Ta)]]
    return {"mean_px": round(statistics.mean(d), 2), "max_px": round(max(d), 1), "duration_diff_ms": round(abs(Ta - Tb), 1)}


# ---------------- running on one phone

class TouchQA:
    def __init__(self, dev, base_seed, humans):
        self.d = dev
        self.id = dev.p["id"]
        self.seed = device_seed(base_seed, self.id)
        self.humans = human_swipes(humans)
        self.P = plan(self.seed, self.id, self.humans)
        self.log = []        # what the lab sent, in order, with source labels
        self.t_events = 0.0

    # -- page plumbing
    def events(self, kind):
        from urllib.parse import quote
        ev = _http(SITE + "/touchqa/events?d=%s&kind=%s" % (quote(self.id), kind)) or []
        return ev if isinstance(ev, list) else []

    def wait_event(self, kind, pred=lambda e: True, seconds=20):
        t0 = time.time()
        while time.time() - t0 < seconds:
            got = [e for e in self.events(kind) if pred(e)]
            if got:
                return got[-1]
            time.sleep(.4)
        return None

    def cmd(self, task, params=None):
        r = _http(SITE + "/touchqa/cmd?d=" + self.id, {"task": task, "params": params or {}})
        n = (r or {}).get("n")
        lay = self.wait_event("layout", lambda e: (e.get("data") or {}).get("n") == n, 20) if task != "end" else None
        if task != "end" and not lay:
            raise RuntimeError("the page did not show task %s" % task)
        return n, (lay or {}).get("data")

    def to_screen(self, x, y):
        m = self.m
        return m["ox"] + x * m["dpr"], m["oy"] + y * m["dpr"]

    # -- input
    def tap(self, x, y, source, hold_ms=None):
        sx, sy = self.to_screen(x, y)
        self.log.append({"at": round(time.time(), 3), "what": "tap" if not hold_ms else "hold %d ms" % hold_ms, "css": [round(x, 1), round(y, 1)], "source": source})
        if source == "os-input/adb":
            if hold_ms:
                self.d.sh("input swipe %d %d %d %d %d" % (sx, sy, sx, sy, hold_ms))
            else:
                self.d.sh("input tap %d %d" % (sx, sy))
        else:
            self.d.driver_stroke(self.dev, [(sx, sy, 0), (sx, sy, hold_ms or 60)])

    def stroke(self, css_path, source, what):
        """css_path [(t_ms, x, y)]."""
        self.log.append({"at": round(time.time(), 3), "task": getattr(self, "cur_task", None), "what": what, "from": [round(css_path[0][1], 1), round(css_path[0][2], 1)],
                         "to": [round(css_path[-1][1], 1), round(css_path[-1][2], 1)], "ms": css_path[-1][0], "source": source})
        if source == "os-input/adb":
            a, b = self.to_screen(*css_path[0][1:]), self.to_screen(*css_path[-1][1:])
            self.d.sh("input swipe %d %d %d %d %d" % (a[0], a[1], b[0], b[1], max(1, int(css_path[-1][0]))))
        else:
            pts, prev = [], 0
            for t, x, y in css_path:
                sx, sy = self.to_screen(x, y)
                pts.append((sx, sy, max(0.0, t - prev))); prev = t
            self.d.last_writer = None
            self.d.driver_stroke(self.dev, pts)
            if getattr(self.d, "last_writer", None):
                self.log[-1]["writer"] = self.d.last_writer     # how late the timed writer really was (its own clock)

    # -- tasks
    def t_targets(self, p, lay):
        rects = lay["rects"]
        for tp in p["taps"]:
            x, y, w, h = rects["t%d" % tp["target"]]
            self.tap(x + w / 2 + tp["dx"], y + h / 2 + tp["dy"], tp["source"])
            time.sleep(.7)

    def t_longpress(self, p, lay):
        x, y, w, h = lay["rects"]["lp"]
        for hd in p["holds"]:
            self.tap(x + w / 2, y + h / 2, hd["source"], hold_ms=hd["ms"])
            time.sleep(1.2)

    def t_fling(self, p, lay):
        x, y, w, h = lay["rects"]["list"]
        for g in p["gestures"]:
            d = g["dist"] * h
            y0, y1 = (y + h * .8, y + h * .8 - d) if g["dir"] > 0 else (y + h * .2, y + h * .2 + d)
            n = max(2, int(g["ms"] / 8)) if g["source"] == "os-input/driver" else 1
            self.stroke([(g["ms"] * k / n, x + w / 2, y0 + (y1 - y0) * k / n) for k in range(n + 1)], g["source"], "%s %d px in %d ms" % (g["kind"], d, g["ms"]))
            time.sleep(p.get("wait_s", 3.5))   # flings on these emulators stop about 1.3 s after release (run 49021262704)

    t_flingstudy = t_fling

    def t_dragdrop(self, p, lay):
        vw, vh = lay["vw"], lay["vh"]
        for dg in p["drags"]:
            gx, gy = dg["grab"]
            x0, y0 = dg["from"][0] * vw + gx, dg["from"][1] * vh + gy
            x1, y1 = dg["to"][0] * vw + gx, dg["to"][1] * vh + gy
            n = max(8, dg["ms"] // 12)
            path = []
            for k in range(n + 1):
                u = k / n
                e = u * u * (3 - 2 * u)                       # ease in and out along the way
                side = math.sin(math.pi * u) * dg["bend"]     # a slight bow; start and end points are exact
                path.append((dg["ms"] * u, min(vw - 8, max(8, x0 + (x1 - x0) * e - (y1 - y0) * side)), y0 + (y1 - y0) * e + (x1 - x0) * side))
            path += [(dg["ms"] + 60, x1, y1), (dg["ms"] + 120, x1, y1)]   # rest on the spot before lifting
            self.stroke(path, dg["source"], "drag and drop")
            time.sleep(1.2)

    def t_interrupt(self, p, lay):
        bx, by, bw, bh = lay["rects"]["box"]
        nx, ny, nw, nh = lay["rects"]["next"]
        for it in p["items"]:
            self.tap(bx + bw / 2, by + bh / 2, it["source"], hold_ms=it["hold_ms"])
            time.sleep(1.0)
            self.tap(nx + nw / 2, ny + nh / 2, "os-input/adb")
            time.sleep(.8)

    def t_longscroll(self, p, lay):
        x, y, w, h = lay["rects"]["list"]
        d = p["dist"] * h
        self.longscroll_log = []
        for k in range(1, p["max_flings"] + 1):
            n = max(2, int(p["ms"] / 8))
            self.stroke([(p["ms"] * q / n, x + w / 2, y + h * .8 - d * q / n) for q in range(n + 1)], p["source"], "long scroll fling %d" % k)
            pos = self.wait_event("pos", lambda e, k=k: (e.get("data") or {}).get("n") == self.cur_n and (e.get("data") or {}).get("k") >= k, 8)
            self.longscroll_log.append({"fling": k, "page_reported": (pos or {}).get("data")})
            if pos and pos["data"]["top"] >= pos["data"]["max"] - 1:
                break

    def t_soak(self, p, lay):
        rects, t_end, k = lay["rects"], time.time() + p["seconds"], 0
        self.soak_sent = []
        while time.time() < t_end and k < len(p["taps"]):
            tp = p["taps"][k]
            x, y, w, h = rects["t%d" % tp["target"]]
            self.tap(x + w / 2 + tp["dx"], y + h / 2 + tp["dy"], tp["source"])
            self.soak_sent.append(k)
            k += 1
            time.sleep(.55)

    def t_offline(self, p, lay):
        x, y, w, h = lay["rects"]["btn"]
        tap = lambda: (self.tap(x + w / 2, y + h / 2, "os-input/adb"), time.sleep(1.5))
        steps = []
        tap()
        steps.append({"did": "airplane mode on", "out": self.d.sh("cmd connectivity airplane-mode enable")[1].strip()[:80]})
        seen = self.wait_event("net", lambda e: (e.get("data") or {}).get("n") == self.cur_n and (e.get("data") or {}).get("online") is False, 12)
        steps.append({"lab_saw_offline_report": bool(seen)})
        time.sleep(2)
        tap()
        steps.append({"did": "airplane mode off", "out": self.d.sh("cmd connectivity airplane-mode disable")[1].strip()[:80]})
        back = self.wait_event("net", lambda e: (e.get("data") or {}).get("n") == self.cur_n and (e.get("data") or {}).get("online") is True, 45)
        steps.append({"lab_saw_online_report": bool(back)})
        time.sleep(3)
        tap()
        self.offline_steps = steps

    def t_hswipe(self, p, lay):
        x, y, w, h = lay["rects"]["strip"]
        for s in p["swipes"]:
            cx, cy = x + w / 2, y + h * s["y"]
            a, b = cx - s["dx_css"] / 2, cx + s["dx_css"] / 2
            n = max(2, int(s["ms"] / 16))
            self.stroke([(s["ms"] * k / n, a + (b - a) * k / n, cy) for k in range(n + 1)], s["source"], "swipe %+d px" % s["dx_css"])
            time.sleep(1.0)

    def t_typing(self, p, lay, n):
        self.typing_attempts = []
        for attempt in (1, 2):
            x, y, w, h = lay["rects"]["box"]
            self.tap(x + w / 2, y + h / 2, "os-input/adb"); time.sleep(1.2)
            for kind, v in p["steps"]:
                if kind == "text":
                    self.d.sh("input text '%s'" % v.replace(" ", "%s"))
                else:
                    for _ in range(v):
                        self.d.sh("input keyevent 67")
                self.log.append({"at": round(time.time(), 3), "what": "%s %s (attempt %d)" % (kind, v, attempt), "source": "os-input/adb (key events)"})
                time.sleep(.8)
            # the page reports each input by a network message; wait up to 3 s for the last one (run 49026070921 checked too early)
            t_end = time.time() + 3
            while True:
                # one network message per input event; they can arrive out of order, so sort by the page's own count
                # (runs up to 49153552552 took the last to arrive, and twice read 'test cas' while the box held 'test case')
                typed = sorted((e["data"] for e in self.events("typed") if e["data"].get("n") == n), key=lambda d: d.get("seq", 0))
                if (typed and typed[-1]["value"] == p["expect"]) or time.time() > t_end:
                    break
                time.sleep(.3)
            self.typing_attempts.append({"attempt": attempt, "page_saw_letters": typed[-1]["len"] if typed else 0, "value": typed[-1]["value"] if typed else ""})
            if typed and typed[-1]["value"] == p["expect"]:
                break
            # keep evidence of the miss, then show the task again (empty box) for the second attempt
            self.d.screenshot("touchqa-typing-miss-%d" % attempt)
            self.typing_attempts[-1]["focus"] = self.d.sh("dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'", timeout=30)[1].strip()[:300]
            if attempt == 1:
                n, lay = self.cmd("typing", p)
                self.typing_n = n

    def t_nav(self, p, lay):
        x, y, w, h = lay["rects"]["go"]
        for s in p["steps"]:
            if s == "go":
                self.tap(x + w / 2, y + h / 2, "os-input/adb")
            else:
                self.d.sh("input keyevent 4")
                self.log.append({"at": round(time.time(), 3), "what": "Android back key", "source": "os-input/adb (key event)"})
            time.sleep(1.5)

    def pad_css(self, item, rect):
        x, y, w, h = rect
        if "human" in item:   # the recorded swipe, moved and scaled into the pad, its own timing kept
            pts = item["human"]["pts"]
            xs, ys = [q[1] for q in pts], [q[2] for q in pts]
            bw, bh = max(1, max(xs) - min(xs)), max(1, max(ys) - min(ys))
            s = min(w * .7 / bw, h * .6 / bh)
            cx, cy = (max(xs) + min(xs)) / 2, (max(ys) + min(ys)) / 2
            t0 = pts[0][0]
            return [(q[0] - t0, x + w / 2 + (q[1] - cx) * s, y + h / 2 + (q[2] - cy) * s) for q in pts]
        sp = item["spec"]
        if item["source"] == "os-input/adb":
            return [(0, x + w * sp["from"][0], y + h * sp["from"][1]), (sp["ms"], x + w * sp["to"][0], y + h * sp["to"][1])]
        return [(t, x + w * fx, y + h * fy) for t, fx, fy in model_path(sp)]

    def t_pad(self, p, lay):
        rect = lay["rects"]["pad"]
        self.pad_sent = []
        for item in p["paths"]:
            css = self.pad_css(item, rect)
            for r in range(item["repeat"]):
                self.stroke(css, item["source"], "pad %s (run %d)" % (item["id"], r + 1))
                self.pad_sent.append({"id": item["id"], "run": r + 1, "source": item["source"], "css": css,
                                      "from_session": (item.get("human") or {}).get("session")})
                time.sleep(1.0)

    def t_pinch(self, p, lay):
        x, y, w, h = lay["rects"]["area"]
        cx, cy, side = x + w / 2, y + h * .55, min(w, h)
        for q in p["gestures"]:
            n = max(2, int(q["ms"] / 12))
            pts = []
            for k in range(n + 1):
                u = min_jerk(k / n)
                r = (q["r0"] + (q["r1"] - q["r0"]) * u) * side
                a = math.radians(q["a0"] + q["turn"] * u)
                pts.append((q["ms"] * k / n, cx - r * math.cos(a), cy - r * math.sin(a), cx + r * math.cos(a), cy + r * math.sin(a)))
            self.log.append({"at": round(time.time(), 3), "what": "%s (scale %.2f, turn %+d deg, %d ms)" % (q["name"], q["r1"] / q["r0"], q["turn"], q["ms"]),
                             "source": q["source"]})
            scr = [(t,) + self.to_screen(a, b) + self.to_screen(c, d) for t, a, b, c, d in pts]
            self.d.driver_stroke2(self.dev, scr)
            time.sleep(1.2)

    def t_rotate(self, p, lay):
        x, y, w, h = lay["rects"]["plus"]
        for _ in range(p["taps_before"]):
            self.tap(x + w / 2, y + h / 2, "os-input/adb"); time.sleep(.6)
        self.d.sh("settings put system accelerometer_rotation 0; settings put system user_rotation 1")
        self.log.append({"at": round(time.time(), 3), "what": "screen turned to landscape (settings user_rotation 1)", "source": "os setting"})
        self.wait_event("orient", lambda e: e["data"]["w"] > e["data"]["h"], 12)
        time.sleep(1.5)
        self.d.sh("settings put system user_rotation 0")
        self.log.append({"at": round(time.time(), 3), "what": "screen turned back to portrait", "source": "os setting"})
        self.wait_event("orient", lambda e: e["data"]["w"] < e["data"]["h"] and e["server_t"] > time.time() - 10, 12)
        time.sleep(1.5)
        for _ in range(p["taps_after"]):
            self.tap(x + w / 2, y + h / 2, "os-input/adb"); time.sleep(.6)

    # -- whole run
    def open_page(self):
        d = self.d
        d.sh("am force-stop com.android.chrome")
        d.sh("echo '_ --disable-fre --no-default-browser-check --no-first-run' > /data/local/tmp/chrome-command-line")
        d.sh("am start -a android.intent.action.VIEW -n com.android.chrome/com.google.android.apps.chrome.Main -d '%s/touchqa?d=%s'" % (LOCAL, self.id))
        t0 = time.time()
        while time.time() - t0 < 40 and not self.events("ready"):
            d.tap_ids(["signin_fre_dismiss_button", "terms_accept", "negative_button"], seconds=4)
            time.sleep(2)
        time.sleep(2)
        W, H = d.p["width"], d.p["height"]
        d.sh("input tap %d %d" % (W // 2, H // 2))
        c = self.wait_event("calib", seconds=15)
        if not c:
            raise RuntimeError("the touch QA page did not see the start tap")
        c = c["data"]
        self.m = {"dpr": c["dpr"], "ox": W / 2 - c["x"] * c["dpr"], "oy": H / 2 - c["y"] * c["dpr"], "vw": c["vw"], "vh": c["vh"]}

    def configure(self):
        cfg = self.P["config"]
        before = {"font_scale": self.d.sh("settings get system font_scale")[1].strip(),
                  "long_press_timeout": self.d.sh("settings get secure long_press_timeout")[1].strip()}
        self.d.sh("settings put system font_scale %s; settings put secure long_press_timeout %d" % (cfg["font_scale"], cfg["long_press_timeout"]))
        after = {"font_scale": self.d.sh("settings get system font_scale")[1].strip(),
                 "long_press_timeout": self.d.sh("settings get secure long_press_timeout")[1].strip()}
        return {"before": before, "set": cfg, "read_back": after}

    def run(self):
        self.dev = self.d.touch_device()
        conf = self.configure()
        self.open_page()
        timings, layouts = {}, {}
        for task in self.P["order"]:
            t0 = time.time()
            self.cur_task = task
            if task == "typing":
                # the on-screen keyboard is turned off before the box gets focus, so no keyboard comes and goes mid-test
                with self.d.no_keyboard():
                    n, lay = self.cmd(task, self.P[task])
                    layouts[task] = lay["rects"]
                    self.t_typing(self.P[task], lay, n)
                    self.cmd("idle")   # the box gives up focus before the keyboard is switched back on
            else:
                n, lay = self.cmd(task, self.P[task] if task != "pad" else {})
                self.cur_n = n
                layouts[task] = lay["rects"]
                layouts.setdefault("_page_state", {})[task] = {"focus": lay.get("focus"), "visible_h": lay.get("visible_h"), "vh": lay.get("vh")}
                getattr(self, "t_" + task)(self.P[task], lay)
            time.sleep(1)
            timings[task] = round(time.time() - t0, 1)
        self.cmd("end")
        saved = self.wait_event("saved", seconds=20)
        results = {e["data"]["task"]: e["data"] for e in self.events("result")}
        self.d.sh("settings put system font_scale 1.0; settings put secure long_press_timeout 400; settings put system user_rotation 0")
        self.d.sh("input keyevent 3")
        return {"seed": self.seed, "plan_hash": self.P["hash"], "order": self.P["order"], "config": conf, "calib": self.m,
                "sent": self.log, "results": results, "layouts": layouts, "typing_attempts": getattr(self, "typing_attempts", []), "longscroll_log": getattr(self, "longscroll_log", []),
                "soak_sent": getattr(self, "soak_sent", []), "offline_steps": getattr(self, "offline_steps", []), "pad_sent": getattr(self, "pad_sent", []), "task_seconds": timings,
                "saved": bool(saved), "plan": {k: v for k, v in self.P.items() if k not in ("pad",)},
                "pad_plan": [{k: v for k, v in it.items() if k != "human"} | ({"from_session": it["human"]["session"]} if "human" in it else {})
                             for it in self.P["pad"]["paths"]]}


def _http(url, data=None):
    import urllib.request
    body = None if data is None else json.dumps(data).encode()
    req = urllib.request.Request(url, data=body, method="POST" if data is not None else "GET", headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.loads(r.read() or b"{}")
    except Exception:  # noqa: BLE001
        return None


# ---------------- judging (thresholds fixed before any run; see Docs/TOUCH_QA.md)

def pair_by_time(sent_ms, seen_ms, tol=700):
    """Match lab send times (wall clock, ms) with the page's touch-down times (page clock, ms). The two clocks differ by an
    unknown offset; try each offset that lines one seen touch up with one sent gesture and keep the one that matches most.
    Returns, for each sent gesture, the index of the seen touch or None."""
    best = ([None] * len(sent_ms), -1, 0)
    for i in range(len(seen_ms)):
        for j in range(len(sent_ms)):
            off = seen_ms[i] - sent_ms[j]
            used, res, err = set(), [], 0
            for s in sent_ms:
                c = [(abs(seen_ms[q] - off - s), q) for q in range(len(seen_ms)) if q not in used]
                c = [x for x in c if x[0] <= tol]
                if c:
                    e, q = min(c); used.add(q); res.append(q); err += e
                else:
                    res.append(None)
            n = sum(r is not None for r in res)
            if n > best[1] or (n == best[1] and err < best[2]):
                best = (res, n, err)
    return best[0]


def pair_taps(aims, seen, tol=6.0):
    """Match the taps the lab aimed (in order) with the touches the page saw (in order), by where they landed.
    One touch the page never saw must not shift every later pair by one place (run 50190029517, vivo: the first tap was not
    seen and the other ten, each within 0.3 px of its aim, were all judged against the wrong tap).
    Order is kept; a pair needs the touch within tol CSS px of the aim. Returns, for each aim, the index of the seen touch or None."""
    n, m = len(aims), len(seen)
    near = [[math.hypot(aims[i][0] - seen[j][0], aims[i][1] - seen[j][1]) <= tol for j in range(m)] for i in range(n)]
    best = [[0] * (m + 1) for _ in range(n + 1)]
    for i in range(n - 1, -1, -1):
        for j in range(m - 1, -1, -1):
            best[i][j] = max(best[i + 1][j], best[i][j + 1], (1 + best[i + 1][j + 1]) if near[i][j] else 0)
    res, i, j = [None] * n, 0, 0
    while i < n and j < m:
        if near[i][j] and best[i][j] == 1 + best[i + 1][j + 1]:
            res[i] = j; i += 1; j += 1
        elif best[i + 1][j] >= best[i][j + 1]:
            i += 1
        else:
            j += 1
    return res


def tap_pairs(out, task="targets", sent=None):
    """[(planned tap, its aim, the touch the page saw or None)] for a tap task, plus the touches that match no planned tap."""
    sent = out["plan"][task]["taps"] if sent is None else sent
    gs = out["results"][task]["gestures"]
    lay = out.get("layouts", {}).get(task) or {}
    aims = []
    for tp in sent:
        x, y, w, h = lay.get("t%d" % tp["target"], [0, 0, 0, 0])
        aims.append((x + w / 2 + tp["dx"], y + h / 2 + tp["dy"]))
    idx = pair_taps(aims, [(g["pts"][0][1], g["pts"][0][2]) for g in gs])
    extra = [g for q, g in enumerate(gs) if q not in idx]
    return [(tp, a, gs[q] if q is not None else None) for tp, a, q in zip(sent, aims, idx)], extra


def fling_study(out, r, gl):
    """Many flings by both input sources, with the raw touch events Chrome received for each. A measurement of how
    often a fling carries on, and of what differs when one does not. Rule (set before the first run): PASS when
    every fling moved the list more than 1.5 times the finger's distance."""
    sc, t0, gs, tch = r.get("scroll", []), r["t0"], r["gestures"], r.get("touches", [])
    listh = out.get("list_h_css") or 0
    log = [e for e in out.get("sent", []) if e.get("task") == "flingstudy"]
    pair = pair_by_time([e["at"] * 1000 for e in log], [g["t0"] for g in gs]) if len(log) == len(gl) else list(range(len(gl)))
    smax = r.get("scrollMax") or 0
    rows = []
    for k, g in enumerate(gl):
        finger = g["dist"] * listh
        row = {"n": k + 1, "source": g["source"], "dir": g["dir"], "finger_ms": g["ms"], "finger_css": round(finger, 1)}
        if k < len(log) and log[k].get("writer"):
            row["writer"] = log[k]["writer"]
        j = pair[k] if k < len(pair) else None
        if j is None or j >= len(gs):
            row.update({"momentum": False, "why": "the page saw no touch for this gesture"}); rows.append(row); continue
        start = gs[j]["t0"] - t0
        nxt = gs[j + 1]["t0"] - t0 if j + 1 < len(gs) else (sc[-1][0] if sc else start)
        seg = [x for x in sc if start - 20 <= x[0] < nxt]
        if len(seg) < 3:
            row.update({"momentum": False, "why": "no scroll recorded"}); rows.append(row); continue
        moved = abs(seg[-1][1] - seg[0][1])
        row["moved_total_css"] = round(moved, 1)
        row["ratio"] = round(moved / finger, 2) if finger else None
        row["hit_end_of_list"] = bool(smax and (seg[-1][1] <= 1 or seg[-1][1] >= smax - 1))
        row["momentum"] = bool(finger and moved > 1.5 * finger)
        fr = [x for x in sc if start - 50 <= x[0] <= start + g["ms"] + 300]
        row["longest_frame_near_touch_ms"] = round(max([b[0] - a[0] for a, b in zip(fr, fr[1:])] or [0]), 1)
        # what Chrome received: the touch events' own times (from Android), and when the page got them
        tt = [x for x in tch if start - 30 <= x[1] < nxt]
        ends = [i for i, x in enumerate(tt) if x[0] in ("e", "c")]
        if ends:
            tt = tt[:ends[0] + 1]        # this touch only: up to its own lift
        mv = [x for x in tt if x[0] in ("s", "m")]
        end = [x for x in tt if x[0] in ("e", "c")]
        if mv and end:
            e = end[-1]
            last = [x for x in mv if e[1] - x[1] <= 100]
            row["touch"] = {"events": len(tt), "moves": len(mv) - 1, "ended_by": "touchend" if e[0] == "e" else "touchcancel",
                            "contact_ms": round(e[1] - mv[0][1], 1), "travel_css": round(abs(mv[-1][2] - mv[0][2]), 1),
                            "last_move_to_end_ms": round(e[1] - mv[-1][1], 1),
                            "speed_last_100ms_css_per_ms": round(abs(last[-1][2] - last[0][2]) / (last[-1][1] - last[0][1]), 2) if len(last) > 1 and last[-1][1] > last[0][1] else None,
                            "largest_gap_between_moves_ms": round(max([b[1] - a[1] for a, b in zip(mv, mv[1:])] or [0]), 1),
                            "largest_delivery_delay_ms": round(max(x[3] - x[1] for x in tt), 1)}
        rows.append(row)
    by = {}
    for row in rows:
        b = by.setdefault(row["source"], [0, 0]); b[1] += 1; b[0] += bool(row.get("momentum"))
    good = len(rows) == len(gl) and all(x.get("momentum") for x in rows)
    return ("Fling study: 20 flings (10 by each input source, up and down); each must carry on after the finger lifts",
            "PASS" if good else "PARTIAL",
            {"carried_on_by_source": {k: "%d of %d" % tuple(v) for k, v in by.items()},
             "frames_during_study": {"count": len(r.get("frames", [])), "p50_ms": pctl(r["frames"], .5), "p95_ms": pctl(r["frames"], .95)} if r.get("frames") else None,
             "driver_flings_not_written_as_specified": sum(1 for x in rows if (x.get("writer") or {}).get("gap_excess_max_ms", 0) >= 15),
             "flings": rows,
             "rule": "PASS when every fling moves the list more than 1.5 times the finger's distance. The touch fields are measurements, not graded."})


def extra_checks(out):
    """Drag and drop, interrupted touches, long-distance scrolling, a longer session, and going offline. Rules fixed before the first run."""
    R, P, checks = out["results"], out["plan"], []
    # drag and drop
    r = R.get("dragdrop")
    if r:
        rows = []
        for k, dg in enumerate(P["dragdrop"]["drags"]):
            d = r.get("drops", [])[k] if k < len(r.get("drops", [])) else None
            err = round(math.hypot(d["centre"][0] - d["zone"][0], d["centre"][1] - d["zone"][1]), 2) if d else None
            rows.append({"source": dg["source"], "ms": dg["ms"], "dropped": bool(d), "inside_zone": bool(d and d["inside"]), "centre_error_css_px": err,
                         "ended_by": d and d["ended_by"], "moves_seen": d and d["moves"], "ok": bool(d and d["inside"] and err <= 3 and d["ended_by"] == "pointerup")})
        good = sum(x["ok"] for x in rows)
        checks.append(("Drag and drop: a box dragged to a drop zone ends within 3 CSS px of where the lab aimed (6 drags, both input sources)",
                       "PASS" if good == len(rows) and len(r.get("drops", [])) == len(rows) else ("PARTIAL" if good else "FAIL"),
                       {"drags": rows, "drops_the_page_recorded": len(r.get("drops", [])), "rule": "every drag dropped inside the zone, centre within 3 CSS px, ended by a normal release"}))
    else:
        checks.append(("Drag and drop", "FAIL", "the page sent no result for the drag-and-drop task"))
    # interrupted touches
    r = R.get("interrupt")
    if r:
        rows, its, nc = [], r.get("interrupts", []), r.get("nextClicks", [])
        for k, it in enumerate(P["interrupt"]["items"]):
            d = its[k] if k < len(its) and its[k]["kind"] == it["kind"] else None
            slack = 650 if it["kind"] == "busy" else 250
            ok = bool(d and d["released_by"] in ("pointerup", "pointercancel") and d["touches_still_down"] == 0 and d["changed_at"] is not None
                      and abs(d["held_ms"] - it["hold_ms"]) <= slack and any(c["after"] == k + 1 for c in nc))
            rows.append({"what_changed_under_the_finger": {"remove": "the touched element disappeared", "shift": "the touched element moved 140 px",
                                                             "cover": "a layer opened over the page", "busy": "the page was busy for 0.3 s"}[it["kind"]],
                         "source": it["source"], "held_ms_sent": it["hold_ms"], "held_ms_seen": d and d["held_ms"], "released_by": d and d["released_by"],
                         "touches_still_down_after": d and d["touches_still_down"], "next_tap_worked": any(c["after"] == k + 1 for c in nc), "ok": ok})
        good = sum(x["ok"] for x in rows)
        checks.append(("Interrupted touches: when the page changes under a held finger, the release still arrives, nothing stays stuck, and the next tap works",
                       "PASS" if good == len(rows) and len(nc) == len(rows) else ("PARTIAL" if good else "FAIL"),
                       {"holds": rows, "next_taps_registered": len(nc), "rule": "release seen, hold length within 250 ms of what was sent (650 ms when the page was made busy), no touch left down, next tap registers once"}))
    else:
        checks.append(("Interrupted touches", "FAIL", "the page sent no result for the interrupted-touch task"))
    # long-distance scrolling
    r = R.get("longscroll")
    if r:
        stops, mx = r.get("stops", []), r.get("scrollMax") or 0
        finger = P["longscroll"]["dist"] * ((out.get("layouts", {}).get("longscroll") or {}).get("list") or [0, 0, 0, 0])[3]
        tops = [0] + [st["top"] for st in stops]
        steps = [round(b - a, 1) for a, b in zip(tops, tops[1:])]
        reached = bool(stops) and stops[-1]["top"] >= mx - 1
        weak = [k + 1 for k, d in enumerate(steps[:-1]) if finger and d <= 1.5 * finger]
        back = [k + 1 for k, d in enumerate(steps) if d < 0]
        checks.append(("Long-distance scrolling: fling after fling carries a 300-row list (about 24,000 CSS px) to its very end",
                       "PASS" if reached and not weak and not back else ("PARTIAL" if reached else "FAIL"),
                       {"reached_the_end": reached, "flings_used": len(stops), "flings_allowed": P["longscroll"]["max_flings"], "list_length_css_px": mx,
                        "finger_css_px_per_fling": round(finger, 1), "moved_per_fling_css_px": steps, "seconds": round(stops[-1]["t"] / 1000, 1) if stops else None,
                        "flings_without_momentum": weak, "flings_that_went_backwards": back,
                        "rule": "PASS: the end is reached within 40 flings, every fling but the last moves more than 1.5 times the finger, none goes backwards"}))
    else:
        checks.append(("Long-distance scrolling", "FAIL", "the page sent no result for the long-scroll task"))
    # a longer session of repeated taps
    r = R.get("soak")
    if r:
        sent = P["soak"]["taps"][:len(out.get("soak_sent") or [])]
        pairs, extra = tap_pairs(out, "soak", sent)
        lat = r.get("latency", [])
        thirds = []
        for q in range(3):
            part = pairs[len(pairs) * q // 3: len(pairs) * (q + 1) // 3]
            errs = [math.hypot(g["pts"][0][1] - aim[0], g["pts"][0][2] - aim[1]) for tp, aim, g in part if g]
            la = sorted(lat[len(lat) * q // 3: len(lat) * (q + 1) // 3])
            thirds.append({"taps_sent": len(part), "taps_seen": len(errs), "on_target": sum(1 for tp, aim, g in part if g and g.get("on") == "t%d" % tp["target"]),
                           "coordinate_error_mean_css_px": round(statistics.mean(errs), 2) if errs else None, "coordinate_error_max_css_px": round(max(errs), 2) if errs else None,
                           "input_to_frame_p50_ms": la[len(la) // 2] if la else None, "input_to_frame_p95_ms": la[int(len(la) * .95)] if la else None})
        ok = bool(pairs) and not extra and all(t["taps_seen"] == t["taps_sent"] == t["on_target"] and (t["coordinate_error_max_css_px"] or 99) <= 2 for t in thirds)
        seen = sum(t["taps_seen"] for t in thirds)
        checks.append(("Longer session: repeated taps for %d s stay registered and accurate from the first third of the session to the last" % P["soak"]["seconds"],
                       "PASS" if ok else ("PARTIAL" if seen >= len(pairs) * .9 and pairs else "FAIL"),
                       {"seconds_planned": P["soak"]["seconds"], "seconds_taken": round(r.get("duration", 0) / 1000, 1), "taps_sent": len(pairs), "taps_seen": seen,
                        "touches_matching_no_planned_tap": len(extra), "by_third_of_the_session": thirds,
                        "rule": "PASS: every tap seen and on its target, coordinate error at most 2 CSS px in each third. Latency is reported, not graded.",
                        "note": "the length is set by TOUCHQA_SOAK_S; a longer soak (hours) needs its own run"}))
    else:
        checks.append(("Longer session", "FAIL", "the page sent no result for the longer-session task"))
    # going offline and back
    r = R.get("offline")
    if r:
        net = r.get("net", [])
        went = any(x["online"] is False for x in net)
        came = went and net[-1]["online"] is True
        ev = {"what_the_browser_reported": net, "taps_counted": r.get("count"), "requests_to_the_test_site": r.get("fetches"), "lab_steps": out.get("offline_steps"),
              "note": "the test site is on the phone's own loopback address, so it can stay reachable while the phone is offline"}
        if not went:
            checks.append(("Going offline and back (airplane mode) while the page is in use", "NOT TESTED",
                           ev | {"reason": "the browser never reported being offline, so there was no interruption to test"}))
        else:
            checks.append(("Going offline and back (airplane mode) while the page is in use: taps keep working and the page sees the connection return",
                           "PASS" if came and r.get("count") == 3 else "PARTIAL", ev | {"rule": "PASS: offline then online reported, and all 3 taps (before, during, after) counted"}))
    else:
        checks.append(("Going offline and back", "FAIL", "the page sent no result for the offline task (it may not have come back online)"))
    return checks


def judge(out):
    """Returns [(check name, result, evidence)] from one phone's run."""
    R = out["results"]
    P = out["plan"]
    checks = []

    def trusted_touch(gs):
        return all(g.get("trusted") and g.get("type") == "touch" for g in gs)

    # targets: coordinate accuracy, near misses, activation
    r = R.get("targets")
    if r:
        sent = P["targets"]["taps"]
        gs = r["gestures"]
        clicks = r.get("clicks", [])
        pairs, extra = tap_pairs(out)
        rows, acc = [], []
        for tp, aim, g in pairs:
            on = g.get("on") if g else None
            a = g is not None and ((on == "t%d" % tp["target"]) if tp["expect_click"] else (on != "t%d" % tp["target"]))
            acc.append(a)
            rows.append({"target": tp["target"], "size_css": P["targets"]["targets"][tp["target"]][2], "expect_click": tp["expect_click"],
                         "landed_on": on if g else "the page saw no touch for this tap", "source": tp["source"], "as_expected": a})
        ok = not extra and all(g is not None for _, _, g in pairs)
        # a click on target k between this tap and the next counts for this tap
        hit_ids = [c["target"] for c in clicks]
        want = [("t%d" % tp["target"]) for tp in sent if tp["expect_click"]]
        unexpected = [h for h in hit_ids if h not in want]
        coord = out.get("coord_errors", [])
        ok = ok and all(acc) and sorted(set(hit_ids)) == sorted(set(want)) and not unexpected and trusted_touch(gs)
        checks.append(("Tap accuracy: every intended target activated, every deliberate near miss ignored (8 sizes, 48 down to 10 CSS px)",
                       "PASS" if ok else ("PARTIAL" if any(acc) else "FAIL"),
                       {"taps": rows, "taps_planned": len(sent), "touches_the_page_saw": len(gs), "taps_the_page_did_not_see": sum(g is None for _, _, g in pairs),
                        "touches_matching_no_planned_tap": len(extra), "targets_clicked": hit_ids, "unexpected_clicks": unexpected,
                        "coordinate_error_css_px": {"mean": round(statistics.mean(coord), 2) if coord else None, "max": max(coord) if coord else None}}))
        if coord:
            checks.append(("Touch-coordinate accuracy: where the page saw each tap vs where the lab aimed",
                           "PASS" if max(coord) <= 2.0 else ("PARTIAL" if max(coord) <= 6 else "FAIL"),
                           {"mean_css_px": round(statistics.mean(coord), 2), "max_css_px": max(coord), "taps": len(coord), "threshold": "max 2 CSS px for PASS"}))
    else:
        checks.append(("Tap accuracy", "FAIL", "the page sent no result for the targets task"))

    r = R.get("longpress")
    if r:
        holds = P["longpress"]["holds"]
        gs = r["gestures"]
        rows = []
        for h, g in zip(holds, gs):
            rows.append({"held_ms": h["ms"], "source": h["source"], "expect_menu": h["expect_menu"], "menu": g.get("contextmenu"),
                         "menu_after_ms": g.get("contextmenuAt"), "page_saw_ms": g.get("dur")})
        lpt = P["longpress"]["long_press_timeout"]
        good = len(gs) == len(holds) and all(x["menu"] == x["expect_menu"] for x in rows)
        at = [x["menu_after_ms"] for x in rows if x["menu_after_ms"] is not None]
        timing_ok = bool(at) and all(abs(a - lpt) <= 300 for a in at)
        checks.append(("Press and hold: the hold menu opens only for long holds, after this phone's own touch & hold delay",
                       "PASS" if good and timing_ok else ("PARTIAL" if any(x["menu"] == x["expect_menu"] for x in rows) else "FAIL"),
                       {"holds": rows, "setting_ms": lpt, "menu_opened_after_ms": at, "rule": "menu within 300 ms of the setting"}))

    r = R.get("fling")
    if r:
        gl = P["fling"]["gestures"]
        sc = r.get("scroll", [])          # [ms since the task began, scrollTop], one per frame
        t0 = r["t0"]
        gs = r["gestures"]
        listh = out.get("list_h_css") or 0

        def at(t):
            return interp([(a, b, 0) for a, b in sc], t)[0] if sc else 0
        # pair each planned gesture with the page's touch by time, not by list position: if the page misses one touch,
        # position pairing shifts every later pair (run 49153552552, vivo)
        sent = [e["at"] * 1000 for e in out.get("sent", []) if e.get("task", "fling") == "fling" and e.get("what", "").startswith(("fling ", "drag "))]
        pair = pair_by_time(sent, [g["t0"] for g in gs]) if len(sent) == len(gl) else list(range(len(gl)))
        rows = []
        for k, g in enumerate(gl):
            finger = g["dist"] * listh
            row = {"kind": g["kind"], "dir": g["dir"], "finger_ms": g["ms"], "finger_css": round(finger, 1)}
            j = pair[k] if k < len(pair) else None
            if j is None or j >= len(gs):
                row.update({"ok": False, "why": "the page saw no touch for this gesture"}); rows.append(row); continue
            pg = gs[j]
            start = pg["t0"] - t0
            nxt = gs[j + 1]["t0"] - t0 if j + 1 < len(gs) else (sc[-1][0] if sc else start)
            seg = [x for x in sc if start <= x[0] < nxt]
            if len(seg) < 3:
                row.update({"ok": False, "why": "no scroll recorded"}); rows.append(row); continue
            base, release = at(start), start + g["ms"]
            changes = [b[0] for a, b in zip(seg, seg[1:]) if b[1] != a[1]]
            last = changes[-1] if changes else start
            bins = []
            t = release
            while t + 100 <= last:
                bins.append(abs(at(t + 100) - at(t))); t += 100
            slow = [b2 <= b1 * 1.05 + .5 for b1, b2 in zip(bins, bins[1:])]
            row.update({"moved_during_contact_css": round(abs(at(release) - base), 1), "moved_total_css": round(abs(seg[-1][1] - base), 1),
                        "stopped_after_ms": round(last - start), "still_before_next_gesture_ms": round(nxt - last),
                        "speed_per_100ms_css": [round(b, 1) for b in bins[:12]], "slowing_share": round(sum(slow) / len(slow), 2) if slow else None})
            if g["kind"] == "drag":
                row["ok"] = finger > 0 and .8 <= row["moved_total_css"] / finger <= 1.25
            else:
                row["ok"] = (row["moved_total_css"] > 1.5 * finger and len(bins) >= 4 and (row["slowing_share"] or 0) >= .7
                             and row["still_before_next_gesture_ms"] >= 300)
                if len(bins) < 4:
                    row["why"] = "too few 100 ms steps after release to judge slowing down"
            rows.append(row)
        for row, g in zip(rows, gl):
            row["source"] = g["source"]
        by_src = {}
        for row in rows:
            if row["kind"] == "fling":
                b2 = by_src.setdefault(row["source"], [0, 0]); b2[1] += 1; b2[0] += bool(row.get("ok"))
        good = len(rows) == len(gl) and all(x.get("ok") for x in rows)
        checks.append(("Scrolling: slow drags follow the finger (0.8 to 1.25 x), flings carry on, slow down and stop before the next touch",
                       "PASS" if good else ("PARTIAL" if any(x.get("ok") for x in rows) else "FAIL"),
                       {"gestures": rows, "flings_ok_by_source": {k: "%d of %d" % tuple(v) for k, v in by_src.items()}, "rule": "drag: total 0.8-1.25 x finger; fling: total > 1.5 x finger, at least 70% of 100 ms steps no faster than the one before, "
                                                  "and the list still for at least 300 ms before the next touch"}))

    r = R.get("hswipe")
    if r:
        sw = P["hswipe"]["swipes"]
        page, exp = 4, []
        for s in sw:
            if abs(s["dx_css"]) > 50:
                page = max(0, min(8, page + (1 if s["dx_css"] < 0 else -1)))
            exp.append(page)
        got = [x["page"] for x in r.get("pages", [])]
        checks.append(("Sideways swipes: each swipe moved the pages the right way; the short one (under 50 px) did not",
                       "PASS" if got == exp else ("PARTIAL" if got else "FAIL"),
                       {"expected_pages": exp, "page_after_each_swipe": got, "swipes": [{"dx_css": s["dx_css"], "ms": s["ms"], "source": s["source"]} for s in sw],
                        "page_measured_dx": [x["dx"] for x in r.get("pages", [])]}))

    r = R.get("typing")
    if r:
        att = out.get("typing_attempts") or []
        ok = r.get("value") == P["typing"]["expect"]
        res = "FAIL" if not ok else ("PASS" if len(att) <= 1 else "PARTIAL")
        checks.append(("Keyboard input with a correction (typed 'tesr', deleted one letter, typed 't case')", res,
                       {"expected": P["typing"]["expect"], "box_value": r.get("value"), "input_events": len(r.get("keys", [])), "attempts": att,
                        "keys_that_reached_the_box": "".join((k[1] if len(k[1]) == 1 else "<%s>" % k[1]) for k in r.get("keydowns", [])),
                        "rule": "PASS only when the first attempt gives the expected text; a second attempt that works is PARTIAL"}))

    r = R.get("nav")
    if r:
        checks.append(("Navigation: two levels forward, then Android's back key twice",
                       "PASS" if r.get("views") == P["nav"]["expect"] else "FAIL", {"expected_levels": P["nav"]["expect"], "levels_seen": r.get("views")}))

    r = R.get("flingstudy")
    if r and P.get("flingstudy"):
        checks.append(fling_study(out, r, P["flingstudy"]["gestures"]))

    r = R.get("pinch")
    if r:
        gl = P["pinch"]["gestures"]
        got = r.get("pinches", [])
        rows, ok = [], len(got) == len(gl)
        for q, g in zip(gl, got):
            ws, wa = q["r1"] / q["r0"], q["turn"]
            good = abs(g["scale"] - ws) <= .05 * ws and abs(g["angle"] - wa) <= 5
            ok = ok and good
            rows.append({"gesture": q["name"], "expected_scale": round(ws, 3), "page_scale": g["scale"], "expected_turn_deg": wa, "page_turn_deg": g["angle"], "ok": good,
                         "at_last_drawn_frame": g.get("last_frame")})
        twos = sum(1 for k in range(0, len(r.get("gestures", [])) - 1) if r["gestures"][k + 1]["t0"] - r["gestures"][k]["t0"] < 20) if r.get("gestures") else 0
        checks.append(("Two-finger gestures: pinch out, pinch in and rotate, read by the page from two touches at once",
                       "PASS" if ok else ("PARTIAL" if got else "FAIL"),
                       {"gestures": rows, "touch_points_seen": len(r.get("gestures", [])), "finger_pairs_down_together": twos,
                        "rule": "scale within 5% and turn within 5 degrees of what the lab drew; sent only through the touchscreen driver (Android's input command has no two-finger mode)"}))

    r = R.get("rotate")
    if r:
        o = r.get("orient", [])
        land = [x for x in o if x["w"] > x["h"]]
        back = [x for x in o if x["w"] < x["h"]]
        kept = bool(land) and all(x["count"] == P["rotate"]["taps_before"] for x in land)
        ok = kept and bool(back) and r.get("count") == P["rotate"]["taps_before"] + P["rotate"]["taps_after"]
        checks.append(("Orientation: the page reflowed to landscape and back and kept its state (counter)",
                       "PASS" if ok else ("PARTIAL" if land else "FAIL"),
                       {"viewport_changes": o, "final_count": r.get("count"), "expected_count": P["rotate"]["taps_before"] + P["rotate"]["taps_after"]}))

    # pad: replay and model-path fidelity, repeatability
    r = R.get("pad")
    fid = out.get("fidelity") or []
    if r:
        reg = [f for f in fid if f["fidelity"].get("registered")]
        devs = [f["fidelity"]["path_dev_mean_px"] for f in reg]
        ok = len(reg) == len(fid) and devs and max(devs) <= 2.0
        checks.append(("Path fidelity: each specified path (model-generated, adb, recorded-human replay) arrived where the lab drew it",
                       "PASS" if ok else ("PARTIAL" if reg else "FAIL"),
                       {"paths": [{"id": f["id"], "run": f["run"], "source": f["source"], **{k: f["fidelity"].get(k) for k in
                                   ("registered", "path_dev_mean_px", "path_dev_max_px", "shape_error_mean_px", "end_error_px", "duration_ratio",
                                    "sample_gap_specified_ms", "sample_gap_seen_ms", "stall_ms", "longest_page_frame_during_ms", "points_specified", "points_seen")}} for f in fid],
                        "rule": "PASS needs every path registered and mean distance from the drawn line at most 2 CSS px; timing is reported, not graded"}))
        rep = out.get("repeatability") or []
        if rep:
            okr = all(x["between"] and x["between"]["mean_px"] <= 2.0 for x in rep)
            checks.append(("Repeatability: the same specified path sent twice arrived the same way both times",
                           "PASS" if okr else "PARTIAL", {"pairs": rep, "rule": "mean gap between the two runs at most 2 CSS px"}))

    # smoothness and input latency over the whole run
    # the same tasks as before the fling study existed; the study reports its own frame times
    # the same tasks as before the later additions, so these two checks keep measuring what they always measured
    later = ("dragdrop", "interrupt", "longscroll", "soak", "offline", "idle")
    frames = [f for t, x in R.items() if t != "flingstudy" and t not in later for f in x.get("frames", [])]
    lat = [f for t, x in R.items() if t not in later for f in x.get("latency", [])]
    if frames:
        p95 = pctl(frames, .95)
        checks.append(("Smoothness: frame intervals while the lab was touching (emulator, software graphics)",
                       "PASS" if p95 <= 34 else ("PARTIAL" if p95 <= 100 else "FAIL"),
                       {"frames": len(frames), "p50_ms": pctl(frames, .5), "p95_ms": p95, "max_ms": max(frames), "over_50ms": sum(f > 50 for f in frames),
                        "rule": "PASS: 95% of frames within 34 ms (30 fps or better)"}))
    if lat:
        checks.append(("Input-to-frame latency: touch event to the next drawn frame",
                       "PASS" if pctl(lat, .95) <= 100 else "PARTIAL",
                       {"touches": len(lat), "p50_ms": pctl(lat, .5), "p95_ms": pctl(lat, .95), "max_ms": max(lat), "rule": "PASS: 95% within 100 ms"}))
    checks += extra_checks(out)
    # sources: every gesture the page recorded is a trusted touch, and none is called human
    allg = [g for x in R.values() for g in x.get("gestures", [])]
    checks.append(("Input sources: every gesture is labelled with how the lab sent it; the page saw each as a trusted touch",
                   "PASS" if allg and trusted_touch(allg) else "PARTIAL",
                   {"gestures_seen": len(allg), "trusted": sum(1 for g in allg if g.get("trusted")), "types": sorted({g.get("type") for g in allg}),
                    "sources_used": sorted({s["source"] for s in out["sent"]}),
                    "note": "trusted means Android delivered it as touch input; it does not mean a person: every one was sent by the lab"}))
    return checks


def measure(out):
    """Adds lab-side measurements (coordinate errors, path fidelity, repeatability) to one phone's run."""
    R = out["results"]
    r = R.get("targets")
    if r:
        errs = [round(math.hypot(g["pts"][0][1] - aim[0], g["pts"][0][2] - aim[1]), 2) for tp, aim, g in tap_pairs(out)[0] if g is not None]
        out["coord_errors"] = errs
    lf = (out.get("layouts", {}).get("fling") or {}).get("list")
    out["list_h_css"] = lf[3] if lf else None
    if R.get("fling"):
        R["fling"]["listh"] = out["list_h_css"]
    r = R.get("pad")
    if r:
        sent = out.get("pad_sent", [])
        gs = r["gestures"]
        fid = []
        for s, g in zip(sent, gs):
            seen = [(p[0], p[1], p[2]) for p in g["pts"]]
            ft = r.get("frameTimes") or []
            t0g, t1g = g["t0"], g["t0"] + (g["pts"][-1][0] if g["pts"] else 0)
            during = [b - a for a, b in zip(ft, ft[1:]) if b >= t0g and a <= t1g]
            fd = fidelity([tuple(c) for c in s["css"]], seen)
            fd["longest_page_frame_during_ms"] = round(max(during), 1) if during else None
            fid.append({"id": s["id"], "run": s["run"], "source": s["source"], "from_session": s.get("from_session"), "fidelity": fd, "seen": seen})
        if len(gs) != len(sent):
            for s in sent[len(gs):]:
                fid.append({"id": s["id"], "run": s["run"], "source": s["source"], "fidelity": {"registered": False}})
        out["fidelity"] = fid
        rep = []
        by = {}
        for f in fid:
            by.setdefault(f["id"], []).append(f)
        for k, fs in by.items():
            if len(fs) >= 2 and fs[0].get("seen") and fs[1].get("seen"):
                rep.append({"id": k, "source": fs[0]["source"], "between": path_between(fs[0]["seen"], fs[1]["seen"])})
        out["repeatability"] = rep
    return out
