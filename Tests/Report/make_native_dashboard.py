#!/usr/bin/env python3
"""Builds the five-device dashboard (a static web page) from the native lab's real results.

  python3 Tests/Report/make_native_dashboard.py <results-folder> <output-folder> [--history Docs/qa/native/history.json]

<results-folder> holds native-lab.json and the screenshots from the `ci-results-native` branch. The page shows only
what is in those files: nothing is invented or filled in. Output: index.html, data.json and img/ (smaller copies of
the screenshots).
"""
import argparse
import json
import os
import shutil
import sys

ROWS = ["Genuine execution environment", "Correct operating system", "Browser engine", "Device information",
        "Network connectivity", "Server traffic logging", "Independent sessions", "Physical interaction",
        "Permission testing", "Sensor testing", "Application lifecycle", "Concurrent operation",
        "Application compatibility", "Touch QA", "Interaction research", "Security", "Protection mechanisms"]


def slim_touchqa(t):
    """What the Touch QA view needs: seed, order, settings, and the drawn vs seen paths on the pad."""
    if not t:
        return None
    pad = (t.get("layouts") or {}).get("pad", {}).get("pad")
    sent = {(s["id"], s["run"]): s for s in t.get("pad_sent", [])}
    paths = []
    for f in t.get("fidelity") or []:
        s = sent.get((f["id"], f["run"])) or {}
        paths.append({"id": f["id"], "run": f["run"], "source": f["source"], "from_session": f.get("from_session"),
                      "drawn": [[round(p[1], 1), round(p[2], 1)] for p in s.get("css", [])],
                      "seen": [[p[1], p[2]] for p in f.get("seen") or []], "fidelity": f.get("fidelity")})
    return {"seed": t.get("seed"), "base_seed": t.get("base_seed"), "plan_hash": t.get("plan_hash"), "order": t.get("order"), "config": t.get("config"),
            "task_seconds": t.get("task_seconds"), "sent": t.get("sent"), "pad": pad, "paths": paths, "repeatability": t.get("repeatability")}


def row_status(results):
    """One status for a requirement from its checks: any FAIL -> FAIL; all PASS -> PASS; all NOT TESTED -> NOT TESTED;
    anything else (PARTIAL, or PASS mixed with NOT TESTED) -> PARTIAL."""
    if not results:
        return "NOT TESTED"
    if "FAIL" in results:
        return "FAIL"
    if all(r == "PASS" for r in results):
        return "PASS"
    if all(r == "NOT TESTED" for r in results):
        return "NOT TESTED"
    return "PARTIAL"


def shrink(src, dst, width=360):
    try:
        from PIL import Image
        im = Image.open(src)
        im = im.convert("RGB")
        if im.width > width:
            im = im.resize((width, int(im.height * width / im.width)))
        im.save(dst, "JPEG", quality=78)
        return True
    except Exception:  # noqa: BLE001
        try:
            shutil.copy(src, dst)
            return True
        except Exception:  # noqa: BLE001
            return False


def slim_report(r):
    if not r:
        return None
    keep = {k: r.get(k) for k in ("environment", "device", "display", "memory_storage_battery", "gpu", "locale", "session", "network", "report_upload", "summary")}
    s = dict(r.get("sensors") or {})
    keep["sensors"] = {"readings": s.get("readings"), "count": len(s.get("all_sensors") or []), "names": [x.get("name") for x in s.get("all_sensors") or []],
                       "not_on_this_device": s.get("not_on_this_device"), "no_value_in_4s": s.get("no_value_in_4s"), "result": s.get("result")}
    keep["permissions"] = r.get("permissions")
    return keep


def short(ev, n=260):
    t = ev if isinstance(ev, str) else json.dumps(ev, ensure_ascii=False, default=str)
    t = t.replace("|", "/").replace("\n", " ")
    return t if len(t) <= n else t[:n] + "..."


def write_markdown(path, data):
    """The Part 11 acceptance table and every check behind it, taken only from the lab's results."""
    devs = data["devices"]
    names = {"samsung": "Samsung", "pixel": "Pixel", "xiaomi": "Xiaomi", "vivo": "Vivo", "device5": "Device 5"}
    L = ["# Five-device acceptance report", "",
         "Made by `Tests/Report/make_native_dashboard.py` from the native lab's results (GitHub run %s). "
         "Nothing here is typed in by hand: every status comes from the checks listed below it." % (data.get("run") or "?"), "",
         "**What these five devices are.** Each is a genuine Android 14 system (Google's Android Emulator, x86_64, "
         "Google APIs image) (%s), set up with a maker's screen size, density, language, time zone "
         "and test location. None of them is the maker's hardware, and the report never says so. Android itself reports "
         "manufacturer Google, model sdk_gphone64_x86_64, board ranchu on every one." % (data.get("mode") or "all on one machine"), "",
         "Rule for a row: any FAIL -> FAIL; all PASS -> PASS; all NOT TESTED -> NOT TESTED; anything else -> PARTIAL.", "",
         "| Requirement | " + " | ".join(names.get(d["id"], d["id"]) for d in devs) + " |",
         "|---|" + "---|" * len(devs)]
    for row in data["rows"]:
        L.append("| %s | %s |" % (row, " | ".join(d["acceptance"][row]["status"] for d in devs)))
    tot = data.get("totals") or {}
    L += ["", "Totals over all checks: " + ", ".join("%s %s" % (k, v) for k, v in sorted(tot.items())), ""]
    c = data.get("concurrency") or {}
    if c:
        L += ["Concurrency: %s phones running together for %s s; in-app test runs overlapped for %s s; machines: %s." % (
            len(c.get("running_spans") or {}), c.get("seconds_all_phones_running_together"),
            c.get("seconds_all_in_app_test_runs_overlapped"), short(c.get("machines"), 400)), ""]
    L += ["## What could not be verified here", "",
          "- Genuine human touch: no person touched these phones. Every gesture in these results was sent by the lab "
          "(adb input, or written into the touchscreen driver) and is labelled that way.",
          "- Physical maker hardware (Samsung, Pixel, Xiaomi, vivo): not connected. Results are for emulators with those "
          "makers' screen and region settings.",
          "- Biometrics with a real finger, a real microphone and real camera: the emulator has virtual ones.", ""]
    for d in devs:
        L += ["## %s (%s)" % (d["profile"].get("name"), names.get(d["id"], d["id"])), "",
              "| Result | Check | Evidence |", "|---|---|---|"]
        for ch in d["checks"]:
            L.append("| %s | %s | %s |" % (ch["result"], ch["check"].replace("|", "/"), short(ch["evidence"])))
        L.append("")
    open(path, "w").write("\n".join(L) + "\n")


def traces(lab, human_path):
    """Tap and swipe paths of every research session, small enough for the dashboard."""
    ss = []
    if human_path and os.path.exists(human_path):
        ss += [x for x in json.load(open(human_path)) if x.get("declared") == "human"]
    for d in lab["devices"].values():
        ss += d.get("research_sessions") or []
    return [{"id": s.get("id"), "device": s.get("device"), "declared": s.get("declared"), "viewport": (s.get("env") or {}).get("viewport") if all((s.get("env") or {}).get("viewport") or [0]) else [(s.get("calib") or {}).get("vw", 400), (s.get("calib") or {}).get("vh", 800)],
             "gestures": [{"task": g.get("task"), "pts": [[p[1], p[2]] for p in g["pts"]]} for g in s.get("gestures", []) if g.get("task") in ("taps", "swipes")]}
            for s in ss]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("results")
    ap.add_argument("out")
    ap.add_argument("--history")
    ap.add_argument("--run", default="")
    ap.add_argument("--behaviour", help="report.json from Tests/Research/analyse.py")
    ap.add_argument("--human-sessions", help="sessions a person recorded on the touch research page")
    ap.add_argument("--touch-compare", help="touch_compare.json from Tests/TouchQA/compare.py")
    ap.add_argument("--markdown", help="also write the acceptance report (Markdown) to this file")
    a = ap.parse_args()
    lab = json.load(open(os.path.join(a.results, "native-lab.json")))
    os.makedirs(os.path.join(a.out, "img"), exist_ok=True)
    devices = []
    for did, d in lab["devices"].items():
        imgs = {}
        for kind in ("after-tests", "touch", "chrome", "landscape", "health-prompt", "video", "research-scripted", "touchqa"):
            src = os.path.join(a.results, "native-%s-%s.png" % (did, kind))
            if os.path.exists(src) and os.path.getsize(src) > 1000:
                name = "%s-%s.jpg" % (did, kind)
                if shrink(src, os.path.join(a.out, "img", name)):
                    imgs[kind] = "img/" + name
        cam = os.path.join(a.results, "native-%s-camera.jpg" % did)
        if os.path.exists(cam):
            if shrink(cam, os.path.join(a.out, "img", did + "-camera.jpg"), 320):
                imgs["camera"] = "img/%s-camera.jpg" % did
        acceptance = {}
        for row in ROWS:
            rs = [c["result"] for c in d.get("checks", []) if c.get("row") == row]
            acceptance[row] = {"status": row_status(rs), "checks": [c["check"] for c in d.get("checks", []) if c.get("row") == row]}
        ins = d.get("chrome_inspect") or {}
        devices.append({
            "id": did, "profile": d.get("profile"), "serial": d.get("serial"), "system": d.get("system"), "times": d.get("times"),
            "checks": d.get("checks", []), "report": slim_report(d.get("report")), "touch": d.get("touch"),
            "lifecycle": d.get("lifecycle"), "permission_prompts": d.get("permission_prompts"),
            "health_permission_path": d.get("health_permission_path"), "session_id": d.get("session_id"),
            "chrome": {k: ins.get(k) for k in ("browser", "screen", "time", "canvas", "webgl", "audio", "fonts", "storage", "permissions", "network", "sensors", "battery", "media", "apis", "css")} if ins else None,
            "chrome_server": d.get("chrome_server_report"), "server": d.get("server_report"), "images": imgs, "acceptance": acceptance,
            "touchqa": slim_touchqa(d.get("touchqa")),
        })
    order = ["samsung", "pixel", "xiaomi", "vivo", "device5"]
    devices.sort(key=lambda x: order.index(x["id"]) if x["id"] in order else 9)
    history = json.load(open(a.history)) if a.history and os.path.exists(a.history) else []
    data = {"run": a.run, "started": lab.get("started"), "finished": lab.get("finished"), "image": lab.get("image"),
            "concurrency": lab.get("concurrency"), "mode": lab.get("mode"), "machine": lab.get("machine"), "totals": lab.get("totals"),
            "rows": ROWS, "devices": devices, "history": history,
            "behaviour": json.load(open(a.behaviour)) if a.behaviour and os.path.exists(a.behaviour) else None,
            "traces": traces(lab, a.human_sessions),
            "touch_compare": json.load(open(a.touch_compare)) if a.touch_compare and os.path.exists(a.touch_compare) else None}
    json.dump(data, open(os.path.join(a.out, "data.json"), "w"), default=str)
    here = os.path.dirname(os.path.abspath(__file__))
    shutil.copy(os.path.join(here, "native_dashboard.html"), os.path.join(a.out, "index.html"))
    if a.markdown:
        write_markdown(a.markdown, data)
    print("dashboard written to", a.out, "devices:", [x["id"] for x in devices])


if __name__ == "__main__":
    sys.exit(main())
