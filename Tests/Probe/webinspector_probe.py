#!/usr/bin/env python3
"""Asks the iOS Simulator's own Web Inspector service what Safari reports about network and console.

This is the channel Safari's developer tools (Safari > Develop > Simulator) use: the simulator's
webinspectord listens on a local socket and speaks binary property lists; inside, the page's
inspector speaks the WebKit inspector protocol (Network, Console, Page, Target).
Python standard library only. Nothing is installed.

  webinspector_probe.py <site-url> <udid> <out.json> [driver-url]

With a driver URL, a second round runs while a safaridriver session holds the page.
"""
import glob
import json
import plistlib
import socket
import struct
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid

SITE, UDID, OUT = sys.argv[1].rstrip("/"), sys.argv[2], sys.argv[3]
DRIVER = sys.argv[4].rstrip("/") if len(sys.argv) > 4 else ""
result = {"steps": {}}


def note(name, value):
    result["steps"][name] = value
    print(name, "=>", json.dumps(value, default=str)[:900], flush=True)


class Inspector:
    """The plist-over-socket protocol of webinspectord (as used by Safari's Develop menu)."""

    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.connect(path)
        self.conn = str(uuid.uuid4()).upper()
        self.sender = str(uuid.uuid4()).upper()
        self.inbox = []
        self.apps = {}
        self.listings = {}
        self.next_id = 0
        self.seen = []

    def send(self, selector, argument):
        argument = dict(argument, WIRConnectionIdentifierKey=self.conn)
        data = plistlib.dumps({"__selector": selector, "__argument": argument}, fmt=plistlib.FMT_BINARY)
        self.s.sendall(struct.pack(">I", len(data)) + data)

    def _read(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.s.recv(n - len(buf))
            if not chunk:
                raise EOFError("webinspectord closed the connection")
            buf += chunk
        return buf

    def pump(self, seconds):
        """Reads messages for a while. Keeps track of applications and page listings."""
        end = time.time() + seconds
        while time.time() < end:
            self.s.settimeout(max(0.05, end - time.time()))
            try:
                size = struct.unpack(">I", self._read(4))[0]
                self.s.settimeout(10)
                message = plistlib.loads(self._read(size))
            except socket.timeout:
                return
            selector = message.get("__selector", "")
            argument = message.get("__argument", {})
            self.seen.append({"selector": selector, "keys": sorted(argument)[:12]})
            if selector == "_rpc_reportConnectedApplicationList:":
                self.apps.update(argument.get("WIRApplicationDictionaryKey", {}))
            elif selector in ("_rpc_applicationConnected:", "_rpc_applicationUpdated:"):
                self.apps[argument.get("WIRApplicationIdentifierKey", "?")] = argument
            elif selector == "_rpc_applicationSentListing:":
                self.listings[argument.get("WIRApplicationIdentifierKey", "?")] = argument.get("WIRListingKey", {})
            elif selector == "_rpc_applicationSentData:":
                raw = argument.get("WIRMessageDataKey", b"")
                try:
                    self.inbox.append(json.loads(raw))
                except ValueError:
                    pass
            else:
                self.inbox.append({"selector": selector})

    def pages(self):
        found = []
        for app, listing in self.listings.items():
            for key, page in listing.items():
                found.append({"app": app, "bundle": self.apps.get(app, {}).get("WIRApplicationBundleIdentifierKey", ""),
                              "page": page.get("WIRPageIdentifierKey", key), "type": page.get("WIRTypeKey", ""),
                              "url": page.get("WIRURLKey", ""), "title": page.get("WIRTitleKey", ""),
                              "taken_by": page.get("WIRConnectionIdentifierKey", "")})
        return found

    def attach(self, app, page):
        self.app, self.page, self.target = app, page, None
        self.send("_rpc_forwardSocketSetup:", {"WIRApplicationIdentifierKey": app, "WIRPageIdentifierKey": page,
                                               "WIRSenderKey": self.sender, "WIRAutomaticallyPause": False,
                                               "WIRMessageDataTypeChunkSupportKey": 0})
        self.pump(3)
        for m in self.inbox:
            if m.get("method") == "Target.targetCreated":
                info = m.get("params", {}).get("targetInfo", {})
                if info.get("type") == "page" and not info.get("isProvisional"):
                    self.target = info.get("targetId")
        return self.target

    def command(self, method, params=None, seconds=10):
        """Sends one inspector command to the page (through the Target domain when the page has one)."""
        self.next_id += 1
        mine = self.next_id
        inner = {"id": mine, "method": method, "params": params or {}}
        if self.target:
            self.next_id += 1
            outer = {"id": self.next_id, "method": "Target.sendMessageToTarget",
                     "params": {"targetId": self.target, "message": json.dumps(inner)}}
        else:
            outer = inner
        self.send("_rpc_forwardSocketData:", {"WIRApplicationIdentifierKey": self.app, "WIRPageIdentifierKey": self.page,
                                              "WIRSenderKey": self.sender, "WIRSocketDataKey": json.dumps(outer).encode()})
        end = time.time() + seconds
        while time.time() < end:
            self.pump(0.5)
            for m in self.events():
                if m.get("id") == mine:
                    return m
        return {"error": "no answer"}

    def events(self):
        """Everything the page sent, with Target wrapping removed. Command answers stay in the list."""
        out = []
        for m in self.inbox:
            if m.get("method") == "Target.dispatchMessageFromTarget":
                try:
                    out.append(json.loads(m["params"]["message"]))
                except (KeyError, ValueError):
                    pass
            else:
                out.append(m)
        return out


def summarise(events):
    """Network requests and console messages as Safari's inspector reported them."""
    requests = {}
    console = []
    for e in events:
        method, p = e.get("method", ""), e.get("params", {})
        rid = p.get("requestId")
        if method == "Network.requestWillBeSent":
            entry = requests.setdefault(rid, {"hops": []})
            if p.get("redirectResponse"):
                r = p["redirectResponse"]
                entry["hops"].append({"url": r.get("url"), "status": r.get("status")})
            entry.update(url=p.get("request", {}).get("url"), method=p.get("request", {}).get("method"),
                         type=p.get("type"), started=p.get("walltime") or p.get("timestamp"))
        elif method == "Network.responseReceived":
            r = p.get("response", {})
            requests.setdefault(rid, {"hops": []}).update(status=r.get("status"), mime=r.get("mimeType"),
                                                          timing=bool(r.get("timing")), source=r.get("source"))
        elif method == "Network.loadingFailed":
            requests.setdefault(rid, {"hops": []}).update(failed=p.get("errorText"), canceled=p.get("canceled"))
        elif method == "Network.loadingFinished":
            requests.setdefault(rid, {"hops": []}).update(finished=p.get("timestamp"), metrics=bool(p.get("metrics")))
        elif method == "Console.messageAdded":
            m = p.get("message", {})
            console.append({"level": m.get("level"), "text": (m.get("text") or "")[:200], "url": m.get("url"),
                            "line": m.get("line"), "column": m.get("column"), "stack": len(m.get("stackTrace", {}).get("callFrames", []) if isinstance(m.get("stackTrace"), dict) else m.get("stackTrace") or [])})
    return {"requests": list(requests.values()), "console": console,
            "methods_seen": sorted({e.get("method", "") for e in events if e.get("method")})}


def round_(name, inspector, url, navigate):
    inspector.send("_rpc_getConnectedApplications:", {})
    inspector.pump(2)
    for app in list(inspector.apps):
        inspector.send("_rpc_forwardGetListing:", {"WIRApplicationIdentifierKey": app})
    inspector.pump(3)
    pages = inspector.pages()
    note(name + ": applications", {k: {x: v.get(x) for x in ("WIRApplicationBundleIdentifierKey", "WIRApplicationNameKey", "WIRIsApplicationProxyKey", "WIRIsApplicationActiveKey", "WIRHostApplicationIdentifierKey")} for k, v in inspector.apps.items()})
    note(name + ": pages", pages)
    note(name + ": every message from webinspectord so far", inspector.seen[:40])
    web = [p for p in pages if "safari" in p["bundle"].lower() or "WebContent" in p["bundle"]] or pages
    web = [p for p in web if p["type"] != "WIRTypeAutomation"] + [p for p in web if p["type"] == "WIRTypeAutomation"]
    if not web:
        note(name + ": attach", "no inspectable page")
        return
    chosen = web[-1] if navigate == "driver" else web[0]
    for candidate in [chosen] + [p for p in web if p is not chosen]:
        inspector.inbox = []
        target = inspector.attach(candidate["app"], candidate["page"])
        answer = inspector.command("Network.enable", {}, 8)
        if "error" not in answer or answer.get("error") != "no answer":
            chosen = candidate
            break
    note(name + ": attached", {"page": chosen, "target": target, "network_enable": answer,
                               "first_messages": [m.get("method") or m.get("selector") for m in inspector.inbox[:12]]})
    note(name + ": console enable", inspector.command("Console.enable", {}, 8))
    inspector.command("Page.enable", {}, 5)
    inspector.inbox = []
    if navigate == "inspector":
        note(name + ": navigate", inspector.command("Page.navigate", {"url": url}, 10))
    elif navigate == "driver":
        note(name + ": navigate", navigate_driver(url))
    inspector.pump(15)
    note(name + ": what Safari's inspector reported", summarise(inspector.events()))


def driver_call(method, path, body=None):
    req = urllib.request.Request(DRIVER + path, data=None if body is None else json.dumps(body).encode(), method=method,
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=240) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return {"error": "HTTP %d" % e.code, "body": e.read()[:600].decode("utf-8", "replace")}
    except Exception as e:  # noqa: BLE001 - recorded as evidence
        return {"error": repr(e)}


SESSION = {}


def navigate_driver(url):
    answer = driver_call("POST", "/session/%s/url" % SESSION["id"], {"url": url})
    return {"driver": str(answer)[:200]}


sockets = glob.glob("/private/tmp/com.apple.launchd.*/com.apple.webinspectord_sim.socket")
note("simulator inspector sockets", sockets)
if not sockets:
    json.dump(result, open(OUT, "w"), indent=1, default=str)
    sys.exit(0)

for key in ("WebKitDeveloperExtrasEnabledPreferenceKey", "RemoteInspectorEnabled", "WebInspectorEnabled"):
    subprocess.run(["xcrun", "simctl", "spawn", UDID, "defaults", "write", "com.apple.mobilesafari", key, "-bool", "true"], timeout=60)
subprocess.run(["xcrun", "simctl", "spawn", UDID, "defaults", "write", "com.apple.webinspectord", "RemoteInspectorEnabled", "-bool", "true"], timeout=60)
subprocess.run(["xcrun", "simctl", "terminate", UDID, "com.apple.mobilesafari"], timeout=60)
target_url = SITE + "/redirect?d=wiprobe&to=%2Fnet-test%3Fd%3Dwiprobe"
subprocess.run(["xcrun", "simctl", "openurl", UDID, SITE + "/page2?d=wiopen"], timeout=60)
time.sleep(6)
try:
    inspector = Inspector(sockets[0])
    inspector.send("_rpc_reportIdentifier:", {})
    inspector.pump(2)
    round_("A. no driver, page opened with simctl, navigated by the inspector", inspector, target_url, "inspector")
    inspector.s.close()
except Exception as error:  # noqa: BLE001 - recorded as evidence
    note("A. error", repr(error))

if DRIVER:
    made = driver_call("POST", "/session", {"capabilities": {"alwaysMatch": {"browserName": "safari", "platformName": "iOS",
                                                                             "safari:useSimulator": True, "safari:deviceUDID": UDID}}})
    SESSION["id"] = made.get("value", {}).get("sessionId", "")
    note("B. driver session", SESSION["id"] or str(made)[:300])
    if SESSION["id"]:
        driver_call("POST", "/session/%s/url" % SESSION["id"], {"url": SITE + "/page2?d=wibefore"})
        try:
            inspector = Inspector(sockets[0])
            inspector.send("_rpc_reportIdentifier:", {})
            inspector.pump(2)
            round_("B. while safaridriver holds the page, navigated by the driver", inspector, SITE + "/redirect?d=wiprobe2&to=%2Fnet-test%3Fd%3Dwiprobe2", "driver")
            inspector.s.close()
        except Exception as error:  # noqa: BLE001
            note("B. error", repr(error))
        driver_call("DELETE", "/session/" + SESSION["id"])

json.dump(result, open(OUT, "w"), indent=1, default=str)
