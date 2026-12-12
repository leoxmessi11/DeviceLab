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
        "Permission testing", "Sensor testing", "Application lifecycle", "Concurrent operation"]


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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("results")
    ap.add_argument("out")
    ap.add_argument("--history")
    ap.add_argument("--run", default="")
    a = ap.parse_args()
    lab = json.load(open(os.path.join(a.results, "native-lab.json")))
    os.makedirs(os.path.join(a.out, "img"), exist_ok=True)
    devices = []
    for did, d in lab["devices"].items():
        imgs = {}
        for kind in ("after-tests", "touch", "chrome", "landscape", "health-prompt"):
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
        })
    order = ["samsung", "pixel", "xiaomi", "vivo", "device5"]
    devices.sort(key=lambda x: order.index(x["id"]) if x["id"] in order else 9)
    history = json.load(open(a.history)) if a.history and os.path.exists(a.history) else []
    data = {"run": a.run, "started": lab.get("started"), "finished": lab.get("finished"), "image": lab.get("image"),
            "concurrency": lab.get("concurrency"), "machine": lab.get("machine"), "totals": lab.get("totals"),
            "rows": ROWS, "devices": devices, "history": history}
    json.dump(data, open(os.path.join(a.out, "data.json"), "w"), default=str)
    here = os.path.dirname(os.path.abspath(__file__))
    shutil.copy(os.path.join(here, "native_dashboard.html"), os.path.join(a.out, "index.html"))
    print("dashboard written to", a.out, "devices:", [x["id"] for x in devices])


if __name__ == "__main__":
    sys.exit(main())
