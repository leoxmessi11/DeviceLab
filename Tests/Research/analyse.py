#!/usr/bin/env python3
"""Behaviour analyser for the touch research page (Tests/Research/research.html).

Reads sessions (each the JSON the page saved) and, for each one:
  1. measures it: taps, swipes, timing, typing, the browser's own flags;
  2. classifies it from those measurements alone, without looking at its declared label;
  3. compares that with the declared label (what the lab or the person said the session was).

Classes:
  simulated   events made by a page script: the browser marks them isTrusted = false
  automated   the browser says it is controlled by automation (navigator.webdriver), or the input has machine
              regularity: taps that never move and last the same time, ruler-straight swipes with even sampling
  replay      the gestures repeat a recorded session: same swipe shapes and the same rhythm between taps
  person-like none of the above. This is NOT proof of a person: a good enough fake could land here. A session is
              called human only when a person declared it AND it lands here.

Usage: analyse.py --sessions a.json [b.json ...] --out report.json [--markdown report.md]
Each file is one session or a list of sessions; a native-lab.json is also accepted (its research_sessions).
"""
import argparse
import json
import math
import statistics as st

CLASSES = ["simulated", "automated", "replay", "person-like"]


def load(paths):
    out = []
    for p in paths:
        with open(p) as f:
            d = json.load(f)
        if isinstance(d, dict) and "devices" in d:
            for dev in (d["devices"].values() if isinstance(d["devices"], dict) else d["devices"]):
                out += dev.get("research_sessions") or []
        elif isinstance(d, dict) and "research_sessions" in d:
            out += d["research_sessions"]
        elif isinstance(d, list):
            out += d
        else:
            out.append(d)
    seen, uniq = set(), []
    for s in out:
        if s.get("id") not in seen and s.get("gestures") is not None:
            seen.add(s.get("id"))
            uniq.append(s)
    return uniq


def cv(xs):
    xs = [x for x in xs if x is not None]
    if len(xs) < 2 or st.mean(xs) == 0:
        return None
    return st.pstdev(xs) / st.mean(xs)


def med(xs):
    xs = [x for x in xs if x is not None]
    return st.median(xs) if xs else None


def path_len(pts):
    return sum(math.hypot(b[1] - a[1], b[2] - a[2]) for a, b in zip(pts, pts[1:]))


def lateral(pts):
    """Largest distance of any point from the straight line between first and last, as a share of that line."""
    (x1, y1), (x2, y2) = pts[0][1:3], pts[-1][1:3]
    L = math.hypot(x2 - x1, y2 - y1)
    if L == 0:
        return 0.0
    return max(abs((x2 - x1) * (y1 - p[2]) - (x1 - p[1]) * (y2 - y1)) / L for p in pts) / L


def resample(pts, vw, vh, n=16):
    """Gesture path as n points in viewport fractions, evenly spaced along its length."""
    if len(pts) == 1:
        return [(pts[0][1] / vw, pts[0][2] / vh)] * n
    seg = [0.0]
    for a, b in zip(pts, pts[1:]):
        seg.append(seg[-1] + math.hypot(b[1] - a[1], b[2] - a[2]))
    total = seg[-1] or 1.0
    out, j = [], 0
    for k in range(n):
        d = total * k / (n - 1)
        while j < len(seg) - 2 and seg[j + 1] < d:
            j += 1
        a, b = pts[j], pts[min(j + 1, len(pts) - 1)]
        span = (seg[j + 1] - seg[j]) if j + 1 < len(seg) else 0
        f = 0 if span == 0 else (d - seg[j]) / span
        out.append(((a[1] + (b[1] - a[1]) * f) / vw, (a[2] + (b[2] - a[2]) * f) / vh))
    return out


def features(s):
    vw, vh = (s.get("env") or {}).get("viewport") or [0, 0]
    if not vw or not vh:   # a page opened while the browser was still starting can report 0; the first touch has the size
        c = s.get("calib") or {}
        vw, vh = c.get("vw") or 400, c.get("vh") or 800
    g = [x for x in s["gestures"] if x.get("task") in ("taps", "swipes", "feed")]
    taps = [x for x in g if x["task"] == "taps" and x.get("end") == "up"]
    swipes = [x for x in g if x["task"] == "swipes" and x.get("end") == "up" and len(x["pts"]) >= 2]
    f = {"gestures": len(g)}
    f["untrusted_share"] = round(sum(1 for x in g if not x.get("trusted")) / len(g), 3) if g else None
    f["webdriver"] = bool((s.get("env") or {}).get("webdriver"))
    f["pointer_types"] = sorted({x.get("type") for x in g})
    tdur = [x["pts"][-1][0] for x in taps]
    f["tap_ms_median"] = med(tdur)
    f["tap_ms_cv"] = cv(tdur)
    f["tap_points_median"] = med([len(x["pts"]) for x in taps])
    f["tap_move_px_median"] = med([max(math.hypot(p[1] - x["pts"][0][1], p[2] - x["pts"][0][2]) for p in x["pts"]) for x in taps])
    f["tap_offset_px_median"] = med([math.hypot(x["pts"][-1][1] - x["target"][0], x["pts"][-1][2] - x["target"][1]) for x in taps if x.get("target")])
    gaps = [b["t0"] - (a["t0"] + a["pts"][-1][0]) for a, b in zip(taps, taps[1:])]
    f["tap_gap_ms_median"] = med(gaps)
    f["tap_gap_cv"] = cv(gaps)
    f["tap_gaps"] = gaps
    f["tap_spots"] = [(x["pts"][-1][1] / vw, x["pts"][-1][2] / vh) for x in taps]
    f["contact_sizes"] = len({(p[4], p[5]) for x in g for p in x["pts"]})
    f["pressures"] = len({p[3] for x in g for p in x["pts"]})
    f["swipe_ms_median"] = med([x["pts"][-1][0] for x in swipes])
    f["swipe_straightness_median"] = med([math.hypot(x["pts"][-1][1] - x["pts"][0][1], x["pts"][-1][2] - x["pts"][0][2]) / (path_len(x["pts"]) or 1) for x in swipes])
    f["swipe_lateral_median"] = med([lateral(x["pts"]) for x in swipes])
    f["swipe_sample_cv_median"] = med([cv([b[0] - a[0] for a, b in zip(x["pts"], x["pts"][1:])]) for x in swipes if len(x["pts"]) > 3])
    f["swipe_shapes"] = [resample(x["pts"], vw, vh) + [(x["pts"][-1][0], 0)] for x in swipes]
    ins = [k for k in s.get("keys", []) if k[1] == "input"]
    kg = [b[0] - a[0] for a, b in zip(ins, ins[1:])]
    f["type_inputs"] = len(ins)
    f["type_gap_ms_median"] = med(kg)
    f["type_gap_cv"] = cv(kg)
    f["seconds"] = (s.get("summary") or {}).get("seconds")
    return f


def shape_distance(a, b):
    pa, pb = a[:-1], b[:-1]
    d = st.mean(math.hypot(x[0] - y[0], x[1] - y[1]) for x, y in zip(pa, pb))
    da, db = a[-1][0], b[-1][0]
    return d, abs(da - db) / max(da, db, 1)


def matches_library(f, library):
    """Does this session repeat a recorded one? Returns (session id, reasons) or (None, [])."""
    best = (None, [])
    for lib_id, lf in library:
        why = []
        same = 0
        for sh in f["swipe_shapes"]:
            for lsh in lf["swipe_shapes"]:
                d, dt = shape_distance(sh, lsh)
                if d < 0.012 and dt < 0.12:
                    same += 1
                    break
        if f["swipe_shapes"] and same >= max(2, math.ceil(len(f["swipe_shapes"]) * 0.75)):
            why.append("%d of %d swipes have the same shape and length as swipes of session %s" % (same, len(f["swipe_shapes"]), lib_id))
        # Rhythm alone is not enough: a person repeating the task keeps a steady rhythm too (seen in the recorded
        # iPhone sessions). A replay also puts every tap on the same spot, to a fraction of a pixel.
        pa, pb = f["tap_spots"], lf["tap_spots"]
        if len(pa) >= 5 and len(pa) == len(pb):
            d = [math.hypot(x[0] - y[0], x[1] - y[1]) for x, y in zip(pa, pb)]
            near = sum(1 for v in d if v < 0.004)
            if near >= math.ceil(len(d) * 0.75):
                why.append("%d of its %d taps land on the same spot as in session %s (within 0.4%% of the screen)" % (near, len(d), lib_id))
        if len(why) > len(best[1]):
            best = (lib_id, why)
    return best


def classify(f, library):
    why = []
    if f["untrusted_share"] is not None and f["untrusted_share"] > 0.5:
        return "simulated", ["%.0f%% of gestures are marked untrusted by the browser (made by a page script)" % (f["untrusted_share"] * 100)]
    if f["webdriver"]:
        return "automated", ["the browser reports navigator.webdriver = true"]
    lib_id, rwhy = matches_library(f, library)
    if rwhy:
        return "replay", rwhy
    if f["tap_move_px_median"] is not None and f["tap_move_px_median"] < 0.5 and (f["tap_points_median"] or 0) <= 2:
        why.append("taps never move (median movement %.1f px, %s points per tap)" % (f["tap_move_px_median"], f["tap_points_median"]))
    if f["tap_ms_cv"] is not None and f["tap_ms_cv"] < 0.1:
        why.append("tap durations hardly vary (variation %.0f%%)" % (f["tap_ms_cv"] * 100))
    if f["swipe_lateral_median"] is not None and f["swipe_lateral_median"] < 0.003 and (f["swipe_straightness_median"] or 0) > 0.998:
        why.append("swipes are ruler-straight (largest sideways drift %.2f%% of their length)" % (f["swipe_lateral_median"] * 100))
    if f["tap_offset_px_median"] is not None and f["tap_offset_px_median"] < 1.5:
        why.append("taps land on the exact centre of the dot (median %.1f px away)" % f["tap_offset_px_median"])
    if f["tap_gap_cv"] is not None and f["tap_gap_cv"] < 0.05:
        why.append("the pauses between taps are almost identical (variation %.1f%%)" % (f["tap_gap_cv"] * 100))
    if f["contact_sizes"] <= 1 and f["gestures"] > 3:
        why.append("every touch reports the same contact size")
    if len(why) >= 2:
        return "automated", why
    return "person-like", (["no machine sign found"] + (["weak sign: " + w for w in why]))


def analyse(sessions):
    feats = {s["id"]: features(s) for s in sessions}
    humans = [(s["id"], feats[s["id"]]) for s in sessions if s.get("declared") == "human"]
    rows = []
    for s in sessions:
        f = feats[s["id"]]
        lib = [(i, lf) for i, lf in humans if i != s["id"]]
        cls, why = classify(f, lib)
        declared = s.get("declared") or s.get("mode") or "unspecified"
        expect = {"human": "person-like", "scripted": "automated", "simulated": "simulated", "replay": "replay"}.get(declared)
        rows.append({"id": s["id"], "device": s.get("device"), "declared": declared, "predicted": cls, "reasons": why,
                     "agrees": None if expect is None else expect == cls,
                     "browser": ((s.get("env") or {}).get("ua") or "")[:140], "viewport": (s.get("env") or {}).get("viewport"),
                     "features": {k: (round(v, 3) if isinstance(v, float) else v) for k, v in f.items() if k not in ("swipe_shapes", "tap_gaps", "tap_spots")}})
    matrix = {d: {c: 0 for c in CLASSES} for d in sorted({r["declared"] for r in rows})}
    for r in rows:
        matrix[r["declared"]][r["predicted"]] += 1
    by = {}
    keys = ["untrusted_share", "tap_ms_median", "tap_ms_cv", "tap_move_px_median", "tap_offset_px_median", "tap_gap_ms_median", "tap_gap_cv",
            "contact_sizes", "pressures", "swipe_ms_median", "swipe_straightness_median", "swipe_lateral_median", "swipe_sample_cv_median",
            "type_inputs", "type_gap_ms_median", "type_gap_cv"]
    for d in matrix:
        rs = [r["features"] for r in rows if r["declared"] == d]
        by[d] = {k: (round(med([x.get(k) for x in rs]), 3) if med([x.get(k) for x in rs]) is not None else None) for k in keys}
    judged = [r for r in rows if r["agrees"] is not None]
    return {"sessions": rows, "matrix": matrix, "classes": CLASSES, "medians_by_declared": by,
            "agreement": {"judged": len(judged), "agree": sum(1 for r in judged if r["agrees"])},
            "human_sessions": len(humans)}


LABEL = {"untrusted_share": "Share of gestures the browser marks untrusted", "tap_ms_median": "Tap length (ms)",
         "tap_ms_cv": "Tap length variation", "tap_move_px_median": "Finger movement during a tap (px)",
         "tap_offset_px_median": "Distance from dot centre (px)", "tap_gap_ms_median": "Pause between taps (ms)",
         "tap_gap_cv": "Pause variation", "contact_sizes": "Different contact sizes seen", "pressures": "Different pressure values seen",
         "swipe_ms_median": "Swipe length (ms)", "swipe_straightness_median": "Swipe straightness (1 = straight)",
         "swipe_lateral_median": "Sideways drift (share of swipe)", "swipe_sample_cv_median": "Unevenness of sample timing",
         "type_inputs": "Typing events", "type_gap_ms_median": "Pause between letters (ms)", "type_gap_cv": "Letter pause variation"}


def markdown(rep, title="Behaviour analysis"):
    L = ["# " + title, "",
         "Generated by `Tests/Research/analyse.py` from the touch research page's sessions. Each session is classified from its "
         "measurements alone; the declared label (what the lab ran, or what the person ticked) is only used to check the result.", "",
         "**%d of %d labelled sessions were classified as declared.** Human sessions recorded: %d." % (
             rep["agreement"]["agree"], rep["agreement"]["judged"], rep["human_sessions"]), ""]
    if not rep["human_sessions"]:
        L += ["No person has recorded a session yet, so the replay test and the human column are empty. "
              "Nothing here is presented as human activity.", ""]
    L += ["## Declared against found", "", "| Declared | " + " | ".join(rep["classes"]) + " |", "|---|" + "---|" * len(rep["classes"])]
    for d, row in rep["matrix"].items():
        L.append("| %s | %s |" % (d, " | ".join(str(row[c]) for c in rep["classes"])))
    L += ["", "## What tells them apart (medians per declared kind)", "", "| Measurement | " + " | ".join(rep["medians_by_declared"]) + " |",
          "|---|" + "---|" * len(rep["medians_by_declared"])]
    for k, lab in LABEL.items():
        L.append("| %s | %s |" % (lab, " | ".join("–" if v[k] is None else str(v[k]) for v in rep["medians_by_declared"].values())))
    L += ["", "## Every session", "", "| Session | Device | Declared | Found | Why |", "|---|---|---|---|---|"]
    for r in rep["sessions"]:
        L.append("| %s | %s | %s | %s%s | %s |" % (r["id"], r["device"], r["declared"], r["predicted"],
                 "" if r["agrees"] is None else (" ✓" if r["agrees"] else " ✗"), "; ".join(r["reasons"]).replace("|", "/")))
    L += ["", "## Limits", "",
          "- *person-like* means no machine sign was found. It is not proof that a person did it.",
          "- Human sessions come from an iPhone (Safari/WebKit); automated ones from Chrome on Android emulators. Some differences "
          "(contact size, pressure, sampling rate) come from the device and browser, not only from who moved.",
          "- Replay is found by matching a stored library of recorded sessions; a replay of a session the lab never saw would not match.",
          "- The automated sessions use the lab's own tools; other tools may leave other signs."]
    return "\n".join(L) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sessions", nargs="+", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--markdown")
    a = ap.parse_args()
    rep = analyse(load(a.sessions))
    with open(a.out, "w") as f:
        json.dump(rep, f, indent=1)
    if a.markdown:
        with open(a.markdown, "w") as f:
            f.write(markdown(rep))
    print(json.dumps({"agreement": rep["agreement"], "matrix": rep["matrix"]}))


if __name__ == "__main__":
    main()
