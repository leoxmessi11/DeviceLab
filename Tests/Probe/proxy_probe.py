#!/usr/bin/env python3
"""Checks whether Safari's traffic goes through the computer's proxy setting, and what the proxy sees.

  proxy_probe.py <driver-url> <site-url-through-a-name> <proxy-log.jsonl> <out.json> [capabilities-json]

Python standard library only.
"""
import json
import sys
import time
import urllib.error
import urllib.request

DRIVER, SITE, LOG, OUT = sys.argv[1].rstrip("/"), sys.argv[2].rstrip("/"), sys.argv[3], sys.argv[4]
CAPS = json.loads(sys.argv[5]) if len(sys.argv) > 5 else {"browserName": "safari"}
result = {"capabilities": CAPS, "site": SITE}


def call(method, path, body=None):
    req = urllib.request.Request(DRIVER + path, data=None if body is None else json.dumps(body).encode(), method=method,
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=240) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return {"error": "HTTP %d" % e.code, "body": e.read()[:600].decode("utf-8", "replace")}
    except Exception as e:  # noqa: BLE001 - recorded as evidence
        return {"error": repr(e)}


def log_lines():
    try:
        return [json.loads(line) for line in open(LOG)]
    except OSError:
        return []


made = call("POST", "/session", {"capabilities": {"alwaysMatch": CAPS}})
sid = made.get("value", {}).get("sessionId")
result["session"] = sid or str(made)[:300]
if sid:
    before = len(log_lines())
    target = SITE + "/redirect?d=proxyprobe&to=%2Fnet-test%3Fd%3Dproxyprobe"
    result["open"] = str(call("POST", "/session/%s/url" % sid, {"url": target}))[:200]
    time.sleep(6)
    result["page_url"] = call("GET", "/session/%s/url" % sid).get("value")
    result["page_text"] = str(call("POST", "/session/%s/execute/sync" % sid, {"script": "return document.body.innerText.slice(0,200)", "args": []}).get("value"))[:200]
    seen = log_lines()[before:]
    result["proxy_saw"] = [{k: e.get(k) for k in ("method", "url", "status", "location", "failure", "bytes")} | {"ms": round((e["ended"] - e["started"]) * 1000)} for e in seen]
    result["proxy_saw_count"] = len(seen)
    call("DELETE", "/session/" + sid)
json.dump(result, open(OUT, "w"), indent=1)
print(json.dumps(result, indent=1)[:3000])
