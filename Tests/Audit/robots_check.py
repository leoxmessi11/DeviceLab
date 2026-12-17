#!/usr/bin/env python3
"""Reads the public robots.txt file of a few large platforms, and nothing else.

robots.txt is the file a website publishes for automated visitors, so reading it is the one request those sites expect from a
program. This script does NOT open any other page, does not sign in, and does not use the phones. It says honestly what it is in
its User-Agent. The result shows what each platform asks of automated visitors; it is not a compatibility test of any kind.

Run: python3 Tests/Audit/robots_check.py --out platform_robots.json
"""
import argparse, hashlib, json, time, urllib.error, urllib.request

UA = "DeviceLab-audit/1.0 (reads robots.txt only; test lab; no other pages requested)"
SITES = {"YouTube": "https://www.youtube.com/robots.txt", "Google": "https://www.google.com/robots.txt",
         "Instagram": "https://www.instagram.com/robots.txt", "TikTok": "https://www.tiktok.com/robots.txt",
         "Facebook": "https://www.facebook.com/robots.txt", "Reddit": "https://www.reddit.com/robots.txt",
         "X": "https://x.com/robots.txt", "Beehiiv": "https://www.beehiiv.com/robots.txt"}


def rules_for_everyone(text):
    """The Disallow / Allow lines that apply to 'User-agent: *' (any automated visitor not named elsewhere)."""
    groups, agents, rules, in_rules = [], [], [], False
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].strip()
        if ":" not in line:
            continue
        key, val = [x.strip() for x in line.split(":", 1)]
        key = key.lower()
        if key == "user-agent":
            if in_rules:
                groups.append((agents, rules)); agents, rules, in_rules = [], [], False
            agents.append(val)
        elif key in ("disallow", "allow"):
            in_rules = True
            rules.append((key, val))
    groups.append((agents, rules))
    out = [r for a, rs in groups if "*" in a for r in rs]
    return out, sorted({x for a, _ in groups for x in a})


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    res = {"what_this_is": "Each platform's public robots.txt, fetched once. No other page was requested and no phone was used. "
                           "This is NOT a test of the lab against these platforms; those remain NOT TESTED.",
           "user_agent_sent": UA, "fetched_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "platforms": {}}
    for name, url in SITES.items():
        e = {"url": url}
        try:
            req = urllib.request.Request(url, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=20) as r:
                body = r.read(2_000_000).decode("utf-8", "replace")
                e["status"] = r.status
        except urllib.error.HTTPError as err:
            e["status"], body = err.code, ""
        except Exception as err:
            e["error"], body = str(err)[:200], ""
        if body:
            rules, agents = rules_for_everyone(body)
            dis = [v for k, v in rules if k == "disallow" and v]
            e.update({"bytes": len(body), "sha256": hashlib.sha256(body.encode()).hexdigest(), "named_user_agents": len(agents),
                      "for_any_other_robot": {"disallow_everything": "/" in dis, "disallow_rules": len(dis),
                                              "allow_rules": len([1 for k, _ in rules if k == "allow"]), "first_disallows": dis[:12]},
                      "mentions_terms_or_permission": any(w in body.lower() for w in ("terms", "permission", "prohibited", "written"))})
        res["platforms"][name] = e
        time.sleep(1)
    with open(a.out, "w") as f:
        json.dump(res, f, indent=1)
    for n, e in res["platforms"].items():
        print(n, e.get("status", e.get("error")), (e.get("for_any_other_robot") or {}).get("disallow_everything"))


if __name__ == "__main__":
    try:
        main()
    except Exception as err:   # this check must never fail the run
        print("robots check did not complete:", err)
