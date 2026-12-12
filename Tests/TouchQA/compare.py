"""Recorded-human vs generated touch input: a measurement report, nothing more.

Reads (never writes) the human research dataset and the lab's results, measures the same features on every gesture,
and reports per source: median, spread, count, and a two-sample difference (Kolmogorov-Smirnov D: 0 = the two sets of
numbers have the same distribution, 1 = they do not overlap at all) against the recorded people.

What this is not:
  - not a score of how "human" anything is: a small difference does not make generated input human or authentic;
  - not a training signal: nothing in the lab reads this file's output, and the touch QA plans are fixed in code
    (Tests/TouchQA/touchqa_lab.py). The human dataset's checksum is recorded before and after to show it is unchanged.

Usage: python3 -I compare.py --human Docs/qa/research/human-sessions.json --lab native-lab.json --out touch_compare.json [--markdown X.md]
"""
import argparse
import hashlib
import json
import math
import statistics

PURPOSE = ("The same measurements taken on recorded people (physical iPhone) and on each kind of generated input "
           "(emulated Android phones). It shows how they differ; it does not rate anything as human, and nothing here feeds back into the generator.")
READING = ("Difference is the Kolmogorov-Smirnov D against the recorded people: 0 means the two sets of numbers are spread the same way, 1 means they do not overlap. "
           "A small difference is not evidence of a person or of authenticity, and with few gestures it is uncertain. iPhone (WebKit) and emulated Android (Chrome) "
           "sample touches differently, so part of every difference comes from the device and browser, not from who or what moved.")

FEATURES = [
    ("swipe_ms", "Swipe duration (ms)"),
    ("swipe_gap_ms", "Time between touch samples in a swipe (ms)"),
    ("swipe_straightness", "Straightness (straight distance / path length)"),
    ("swipe_lateral", "Largest sideways deviation (share of swipe length)"),
    ("swipe_peak_at", "Where the top speed falls (share of the swipe's time)"),
    ("tap_ms", "Tap duration (ms)"),
    ("tap_offset_px", "Tap distance from the target centre (CSS px)"),
]


def sha(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


def swipe_features(pts):
    """pts [(t, x, y)] in ms and px."""
    pts = [p for p in pts if p[1] or p[2]]
    if len(pts) < 3:
        return None
    T = pts[-1][0] - pts[0][0]
    L = sum(math.hypot(b[1] - a[1], b[2] - a[2]) for a, b in zip(pts, pts[1:]))
    chord = math.hypot(pts[-1][1] - pts[0][1], pts[-1][2] - pts[0][2])
    if T <= 0 or chord < 20:
        return None
    (x0, y0), (x1, y1) = pts[0][1:3], pts[-1][1:3]
    lat = max(abs((x1 - x0) * (y0 - p[2]) - (x0 - p[1]) * (y1 - y0)) / chord for p in pts)
    gaps = [b[0] - a[0] for a, b in zip(pts, pts[1:]) if b[0] > a[0]]
    sp = [(math.hypot(b[1] - a[1], b[2] - a[2]) / (b[0] - a[0]), (a[0] + b[0]) / 2) for a, b in zip(pts, pts[1:]) if b[0] > a[0]]
    peak_t = max(sp)[1] if sp else None
    return {"swipe_ms": T, "swipe_gap_ms": statistics.median(gaps) if gaps else None, "swipe_straightness": chord / L if L else None,
            "swipe_lateral": lat / chord, "swipe_peak_at": (peak_t - pts[0][0]) / T if peak_t is not None else None}


def research_gestures(session):
    """From a research page session: swipe point lists and taps (with their targets)."""
    sw, taps = [], []
    for g in session.get("gestures") or []:
        pts = [(p[0], p[1], p[2]) for p in g.get("pts") or []]
        if g.get("task") == "swipes":
            sw.append(pts)
        elif g.get("task") == "taps" and pts:
            t = g.get("target")
            taps.append({"ms": pts[-1][0] - pts[0][0], "offset": math.hypot(pts[0][1] - t[0], pts[0][2] - t[1]) if t else None})
    return sw, taps


def ks(a, b):
    a, b = sorted(a), sorted(b)
    if not a or not b:
        return None
    i = j = 0
    d = 0.0
    while i < len(a) and j < len(b):
        v = min(a[i], b[j])
        while i < len(a) and a[i] <= v:
            i += 1
        while j < len(b) and b[j] <= v:
            j += 1
        d = max(d, abs(i / len(a) - j / len(b)))
    return round(d, 2)


def stats(v):
    v = [x for x in v if x is not None]
    if not v:
        return {"n": 0}
    s = sorted(v)
    q = lambda f: s[min(len(s) - 1, int(f * (len(s) - 1) + .5))]
    rd = lambda x: round(x, 3) if abs(x) < 10 else round(x, 1)
    return {"n": len(v), "median": rd(statistics.median(v)), "p25": rd(q(.25)), "p75": rd(q(.75)), "values": [rd(x) for x in v]}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--human", required=True)
    ap.add_argument("--lab", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--markdown")
    a = ap.parse_args()
    h_before = sha(a.human)
    humans = [s for s in json.load(open(a.human)) if s.get("declared") == "human"]
    lab = json.load(open(a.lab))
    devices = lab.get("devices") or {}
    devices = devices.values() if isinstance(devices, dict) else devices

    src = {k: {"swipes": [], "taps": [], "sent": 0, "seen": 0} for k in ("human", "replay", "model", "adb", "simulated")}
    labels = {"human": "Recorded people (physical iPhone)", "replay": "Replay of recorded people (emulator, driver)",
              "model": "Model paths (emulator, driver)", "adb": "Android input command (emulator)", "simulated": "Page-simulated events (emulator)"}
    for s in humans:
        sw, tp = research_gestures(s)
        src["human"]["swipes"] += sw; src["human"]["taps"] += tp
    for d in devices:
        for s in d.get("research_sessions") or []:
            k = {"scripted": "adb", "simulated": "simulated", "replay": "replay"}.get(s.get("mode"))
            if k:
                sw, tp = research_gestures(s)
                src[k]["swipes"] += sw; src[k]["taps"] += tp
        tq = d.get("touchqa") or {}
        for f in tq.get("fidelity") or []:
            k = {"os-input/driver": "model", "os-input/adb": "adb", "replay/driver": "replay"}[f["source"]]
            src[k]["sent"] += 1
            if f["fidelity"].get("registered"):
                src[k]["seen"] += 1
                src[k]["swipes"].append([tuple(p) for p in f.get("seen") or []])

    feats = {}
    for k, v in src.items():
        rows = [x for x in (swipe_features(p) for p in v["swipes"]) if x]
        f = {key: [r[key] for r in rows] for key, _ in FEATURES if key.startswith("swipe")}
        f["tap_ms"] = [t["ms"] for t in v["taps"]]
        f["tap_offset_px"] = [t["offset"] for t in v["taps"] if t["offset"] is not None]
        feats[k] = f
    out_sources = []
    for k in src:
        st = {}
        for key, _ in FEATURES:
            s = stats(feats[k][key])
            if k != "human" and s["n"]:
                s["ks_vs_human"] = ks([x for x in feats[k][key] if x is not None], [x for x in feats["human"][key] if x is not None])
            st[key] = s
        out_sources.append({"key": k, "label": labels[k], "stats": st,
                            "registration": {"sent": src[k]["sent"], "seen": src[k]["seen"]} if src[k]["sent"] else None,
                            "gestures": {"swipes": len(src[k]["swipes"]), "taps": len(src[k]["taps"])}})
    h_after = sha(a.human)
    result = {"purpose": PURPOSE, "reading": READING, "features": [{"key": k, "label": l} for k, l in FEATURES], "sources": out_sources,
              "human_dataset": {"file": a.human, "sessions": len(humans), "sha256_before": h_before, "sha256_after": h_after, "unchanged": h_before == h_after},
              "not_done": ["no parameter of the generator is set from these numbers", "no search for settings that lower the difference",
                           "no claim that a small difference means human or authentic"]}
    json.dump(result, open(a.out, "w"), indent=1)
    if a.markdown:
        L = ["# Recorded people and generated touch input: measurements", "", PURPOSE, "",
             "Human dataset: %d sessions, SHA-256 %s, unchanged by this analysis: %s." % (len(humans), h_before[:16], h_before == h_after), "",
             "| Measure (median, n, difference vs people) | " + " | ".join(s["label"] for s in out_sources) + " |",
             "|---|" + "---|" * len(out_sources)]
        for key, label in FEATURES:
            cells = []
            for s in out_sources:
                v = s["stats"][key]
                cells.append("—" if not v["n"] else "%s (n %d%s)" % (v["median"], v["n"], ", D %s" % v["ks_vs_human"] if v.get("ks_vs_human") is not None else ""))
            L.append("| %s | %s |" % (label, " | ".join(cells)))
        L += ["", "Registration (paths the page recorded / paths the lab sent, touch QA pad): " +
              "; ".join("%s %d/%d" % (s["label"], s["registration"]["seen"], s["registration"]["sent"]) for s in out_sources if s["registration"]), "",
              READING, "", "Not done: " + "; ".join(result["not_done"]) + "."]
        open(a.markdown, "w").write("\n".join(L) + "\n")
    print("touch compare:", {s["key"]: s["gestures"] for s in out_sources}, "human dataset unchanged:", h_before == h_after)


if __name__ == "__main__":
    main()
