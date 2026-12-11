#!/usr/bin/env python3
"""Builds Docs/QA_RESULTS.md from the saved result files of the last test runs.

Reads only what the test runs wrote (Docs/qa/**/*.json). It never changes a result:
  * the five results are PASS, PARTLY, BLOCKED, FAIL and NOT TESTED;
  * a result with any other word is shown as FAIL ("unknown result word"), never as PASS;
  * a result with a missing field is listed under "incomplete entries".

Use:  python3 Tests/Report/make_report.py [results folder] [output file]
Python's standard library only.
"""
import glob
import json
import os
import sys

STATUSES = ["PASS", "PARTLY", "BLOCKED", "FAIL", "NOT TESTED"]
MEANING = {
    "PASS": "Verified successfully using real evidence.",
    "PARTLY": "Some of it works, but limitations remain.",
    "BLOCKED": "Cannot currently be executed or verified.",
    "FAIL": "The test ran and the expected result was not achieved.",
    "NOT TESTED": "No actual test was performed.",
}
FIELDS = ["what_was_tested", "environment", "method", "evidence_location", "limitations", "independently_verified"]


def normalise(entry, source):
    """One result with every field present. Never turns anything into PASS."""
    status = str(entry.get("status", "")).strip()
    out = {"source": source, "area": str(entry.get("area", "")), "check": str(entry.get("check", "")), "evidence": str(entry.get("evidence", ""))}
    if status not in STATUSES:
        out["evidence"] = "Unknown result word '%s' in the result file, so this is counted as FAIL. %s" % (status, out["evidence"])
        status = "FAIL"
    out["status"] = status
    missing = []
    for field in FIELDS:
        value = entry.get(field)
        if value is None or (value == "" and not (field == "limitations" and status == "PASS")):
            missing.append(field)
            value = "" if field == "limitations" and status == "PASS" else "not recorded"
        out[field] = str(value)
    if out["what_was_tested"] == "not recorded":
        out["what_was_tested"] = "%s: %s" % (out["area"], out["check"])
        missing.remove("what_was_tested")
    out["missing_fields"] = missing
    return out


def load(folder):
    results, sources = [], []
    for path in sorted(glob.glob(os.path.join(folder, "**", "*.json"), recursive=True)):
        try:
            with open(path, encoding="utf-8") as handle:
                data = json.load(handle)
        except (OSError, ValueError):
            continue
        checks = data.get("checks") if isinstance(data, dict) else None
        if not isinstance(checks, list) or not checks or not isinstance(checks[0], dict) or "status" not in checks[0]:
            continue
        name = os.path.relpath(path, folder)
        sources.append((name, len(checks)))
        results += [normalise(entry, name) for entry in checks if isinstance(entry, dict)]
    return results, sources


def count(results):
    totals = {status: 0 for status in STATUSES}
    for result in results:
        totals[result["status"]] += 1
    return totals


def cell(text, limit=600):
    text = " ".join(str(text).split()).replace("|", "\\|")
    return text if len(text) <= limit else text[:limit - 1] + "…"


def render(results, sources, extra_lines=()):
    lines = ["# QA results (made from the saved result files)", "",
             "This page is written by `Tests/Report/make_report.py` from the files in `Docs/qa/`. Nobody edits it by hand.", "",
             "## What the five results mean", ""]
    lines += ["| Result | Meaning |", "|---|---|"] + ["| %s | %s |" % (s, MEANING[s]) for s in STATUSES]
    totals = count(results)
    lines += ["", "## Totals", "", "| Result | Count |", "|---|---|"] + ["| %s | %d |" % (s, totals[s]) for s in STATUSES]
    lines += ["| all | %d |" % len(results), ""]
    lines += list(extra_lines)
    lines += ["## By result file", "", "| File | " + " | ".join(STATUSES) + " |", "|---|" + "---|" * len(STATUSES)]
    for name, _ in sources:
        part = count([r for r in results if r["source"] == name])
        lines.append("| `%s` | %s |" % (name, " | ".join(str(part[s]) for s in STATUSES)))
    verified = sum(1 for r in results if r["status"] == "PASS" and r["independently_verified"].lower().startswith("yes"))
    lines += ["", "Of the %d PASS results, %d were confirmed by something other than the tested program (the test website's own record). "
              "The rest were read from the app, browser or device under test." % (totals["PASS"], verified), ""]
    for status in ["FAIL", "BLOCKED", "PARTLY", "NOT TESTED"]:
        chosen = [r for r in results if r["status"] == status]
        lines += ["## %s (%d)" % (status, len(chosen)), ""]
        if not chosen:
            lines += ["None.", ""]
            continue
        for r in chosen:
            lines += ["### %s" % cell(r["what_was_tested"], 200), "",
                      "| | |", "|---|---|",
                      "| Result | **%s** |" % r["status"],
                      "| Browser / device | %s |" % cell(r["environment"]),
                      "| How it was tested | %s |" % cell(r["method"]),
                      "| Evidence | %s |" % cell(r["evidence"], 900),
                      "| Where the evidence is | %s (`%s`) |" % (cell(r["evidence_location"]), r["source"]),
                      "| Limitations | %s |" % cell(r["limitations"], 900),
                      "| Independently verified | %s |" % cell(r["independently_verified"]), ""]
    lines += ["## PASS, by area", "", "| Area | Browser / device | PASS | Independently verified |", "|---|---|---|---|"]
    areas = {}
    for r in results:
        if r["status"] == "PASS":
            key = (r["source"], r["area"])
            entry = areas.setdefault(key, {"n": 0, "yes": 0, "environment": r["environment"]})
            entry["n"] += 1
            entry["yes"] += r["independently_verified"].lower().startswith("yes")
    for (source, area), entry in sorted(areas.items()):
        lines.append("| %s (`%s`) | %s | %d | %d |" % (cell(area, 90), source, cell(entry["environment"], 160), entry["n"], entry["yes"]))
    incomplete = [r for r in results if r["missing_fields"]]
    lines += ["", "## Incomplete entries", ""]
    if incomplete:
        files = sorted({r["source"] for r in incomplete})
        lines += ["%d results lack one or more of the report fields (they come from a run made before the fields existed): %s. "
                  "Their result word is shown unchanged." % (len(incomplete), ", ".join("`%s`" % f for f in files)), ""]
    else:
        lines += ["None: every result has all fields.", ""]
    return "\n".join(lines) + "\n"


def main(argv):
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    folder = argv[1] if len(argv) > 1 else os.path.join(root, "Docs", "qa")
    target = argv[2] if len(argv) > 2 else os.path.join(root, "Docs", "QA_RESULTS.md")
    results, sources = load(folder)
    extra = []
    notes = os.path.join(folder, "RUNS.md")
    if os.path.exists(notes):
        with open(notes, encoding="utf-8") as handle:
            extra = handle.read().splitlines() + [""]
    with open(target, "w", encoding="utf-8") as handle:
        handle.write(render(results, sources, extra))
    totals = count(results)
    print("%d results from %d files: %s" % (len(results), len(sources), ", ".join("%s %d" % (s, totals[s]) for s in STATUSES)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
