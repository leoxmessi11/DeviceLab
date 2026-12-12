#!/usr/bin/env python3
"""Turns the touch research artifact's saved database rows into one sessions file.

The artifact stores a session as a head row (sessions/<id>) and four part rows (sessions/<id>/parts/<task>).
Give the head rows file and, for each session, its parts file (as listed by the artifact database tools,
one JSON object per line with "id" and "data").

Before writing, it drops the time zone and language: the repository is public and those hint at where a
person is. Nothing else about the person is stored by the page.

Usage: export_artifact.py --heads heads.txt --parts SESSION_ID=parts.txt [...] --out human-sessions.json [--merge old.json]
"""
import argparse
import json
import os


def rows(path):
    with open(path) as f:
        return [json.loads(line) for line in f if line.strip()]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--heads", required=True)
    ap.add_argument("--parts", nargs="*", default=[])
    ap.add_argument("--out", required=True)
    ap.add_argument("--merge", help="keep the sessions already in this file")
    a = ap.parse_args()
    parts = {}
    for p in a.parts:
        sid, path = p.split("=", 1)
        parts[sid] = {r["id"]: r["data"] for r in rows(path)}
    out = {}
    if a.merge and os.path.exists(a.merge):
        out = {s["id"]: s for s in json.load(open(a.merge))}
    for r in rows(a.heads):
        s = dict(r["data"])
        sid = s["id"]
        if sid not in parts:
            print("no parts given for", sid, "- skipped")
            continue
        s["gestures"], s["touches"], s["scroll"], s["keys"] = [], [], [], []
        for task in ("taps", "swipes", "feed", "typing"):
            p = parts[sid].get(task) or {}
            s["gestures"] += p.get("gestures") or []
            s["touches"] += p.get("touches") or []
            s["scroll"] += p.get("scroll") or []
            s["keys"] += p.get("keys") or []
        s["gestures"].sort(key=lambda g: g.get("t0", 0))
        env = dict(s.get("env") or {})
        env.pop("tz", None)
        env.pop("language", None)
        s["env"] = env
        s.pop("parts", None)
        s["source"] = "touch research artifact (claude.ai), saved from the person's own phone"
        out[sid] = s
    ss = sorted(out.values(), key=lambda s: s.get("startedAt", ""))
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    with open(a.out, "w") as f:
        json.dump(ss, f, separators=(",", ":"))
    print("wrote", len(ss), "sessions:", [(s["id"], s.get("declared"), len(s["gestures"])) for s in ss])


if __name__ == "__main__":
    main()
