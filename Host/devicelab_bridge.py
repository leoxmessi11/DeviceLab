#!/usr/bin/env python3
"""DeviceLab Bridge: lets the DeviceLab app use phones that are plugged into THIS computer.

What it does
  * finds Android phones and emulators (through Google's adb) and, on a Mac, iPhones and iOS
    simulators (through Apple's own tools), and says honestly what each one is;
  * gives every phone its own address, and ties each browser session to exactly that phone;
  * asks for a key on every request, and can encrypt the connection (--tls);
  * notices when a phone is unplugged and when it comes back;
  * can start and stop Android emulators that already exist on this computer.

It uses only Python's standard library. The programs it talks to are ones you installed yourself:
adb and the emulator (Google), chromedriver (Google), Appium (optional), safaridriver (Apple, Mac only).

  python3 devicelab_bridge.py                 start (prints the address and key to type into the app)
  python3 devicelab_bridge.py --tls           the same, encrypted (needs the openssl program)
  python3 devicelab_bridge.py list            only print the phones that are connected
  python3 devicelab_bridge.py setup-emulators --count 4     create Android emulators for devices 2-5
"""
import argparse
import base64
import hashlib
import hmac
import http.client
import ipaddress
import json
import os
import re
import secrets
import select
import shutil
import socket
import ssl
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse, urlsplit

VERSION = "1.0"
ID_PATTERN = re.compile(r"^[A-Za-z0-9._:-]{1,80}$")
ELEMENT_LIMIT = 20 * 1024 * 1024
EMULATOR_IMAGE = "system-images;android-34;google_apis;x86_64"

# The five DeviceLab devices, and how the real handset names itself. A match is a hint for the
# user, never a claim: the phone's own answer is always shown next to it.
TARGETS = {
    1: {"name": "iPhone 8", "platform": "ios"},
    2: {"name": "Samsung Galaxy S25 Ultra", "platform": "android", "models": [r"^SM-S938"]},
    3: {"name": "vivo X200 Pro", "platform": "android", "models": [r"^V2413$", r"^V2405A$"]},
    4: {"name": "Google Pixel 9 Pro", "platform": "android", "models": [r"^Pixel 9 Pro$"]},
    5: {"name": "Xiaomi 15 Ultra", "platform": "android", "models": [r"^25010PN30[A-Z]$"]},
}


def run(command, timeout=15, input_bytes=None):
    """Runs a program and returns (exit code, output as bytes). Never raises."""
    try:
        done = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout, input=input_bytes)
        return done.returncode, done.stdout
    except FileNotFoundError:
        return 127, ("not found: %s" % command[0]).encode()
    except subprocess.TimeoutExpired:
        return 124, b"timed out"
    except Exception as error:  # noqa: BLE001 - reported to the caller as text
        return 1, str(error).encode()


def text_of(output):
    return output.decode("utf-8", "replace").replace("\r", "")


# ---------------------------------------------------------------- what is connected

def parse_adb_devices(output):
    """`adb devices -l` -> [{"serial", "state", "usb", "transport_model"}]."""
    found = []
    for line in output.splitlines():
        line = line.strip()
        if not line or line.startswith("List of devices") or line.startswith("*"):
            continue
        parts = line.split()
        if len(parts) < 2 or not ID_PATTERN.match(parts[0]):
            continue
        state = parts[1]
        if state == "no" and len(parts) > 2 and parts[2].startswith("permissions"):
            state = "no permissions"
        details = dict(p.split(":", 1) for p in parts[2:] if ":" in p)
        found.append({"serial": parts[0], "state": state, "usb": "usb" in details, "transport_model": details.get("model", "")})
    return found


def parse_getprop(output):
    return dict(re.findall(r"^\[([^\]]+)\]: \[([^\]]*)\]", output, re.M))


def android_kind(serial, props):
    """physical or emulator, from what the phone itself reports."""
    marks = " ".join([props.get("ro.product.model", ""), props.get("ro.product.device", ""), props.get("ro.hardware", ""),
                      props.get("ro.build.characteristics", "")]).lower()
    if serial.startswith("emulator-") or props.get("ro.kernel.qemu") == "1" or props.get("ro.boot.qemu") == "1" \
            or any(word in marks for word in ("sdk_gphone", "emulator", "generic_x86", "goldfish", "ranchu")):
        return "emulator"
    return "physical"


def match_target(platform, manufacturer, model):
    """Which DeviceLab device this phone is, if its own model name says so."""
    for number, target in TARGETS.items():
        if target["platform"] != platform:
            continue
        for pattern in target.get("models", []):
            if re.search(pattern, model or ""):
                return number
    return None


ADVICE = {
    "unauthorized": "Unlock the phone and tap Allow on the question \"Allow USB debugging?\".",
    "offline": "The phone is connected but not answering. Unplug it and plug it in again, or restart the phone.",
    "no permissions": "This computer may not use the phone yet. On Linux, add the Android udev rules; then plug the phone in again.",
    "authorizing": "Waiting for the phone: unlock it and tap Allow.",
    "starting": "Android is still starting on this phone. Wait a moment.",
}


def describe_android(entry, props, chrome_version):
    serial = entry["serial"]
    kind = android_kind(serial, props) if entry["state"] == "device" else ("emulator" if serial.startswith("emulator-") else "unknown")
    model = props.get("ro.product.model", "") or entry.get("transport_model", "").replace("_", " ")
    maker = props.get("ro.product.manufacturer", "")
    state = entry["state"]
    if state == "device":
        # adb answers before Android has finished starting; a browser cannot be opened until it has.
        state = "online" if props.get("sys.boot_completed") == "1" else "starting"
    device = {
        "id": serial, "platform": "android", "kind": kind,
        "state": state,
        "manufacturer": maker, "model": model, "product": props.get("ro.product.device", ""),
        "os_version": props.get("ro.build.version.release", ""), "api_level": props.get("ro.build.version.sdk", ""),
        "chrome_version": chrome_version, "system_fingerprint": props.get("devicelab.system_fingerprint", ""),
        "connection": "emulator" if serial.startswith("emulator-") else ("network" if ":" in serial else "usb"),
        "advice": ADVICE.get(state, ""),
        "routes": ["chrome", "appium"] if state == "online" else [],
    }
    target = match_target("android", maker, model) if kind == "physical" else None
    device["matches_devicelab_device"] = target
    if kind == "emulator":
        device["note"] = "A virtual phone (Google's Android Emulator): a genuine Android system, not a handset."
    elif target:
        device["note"] = "The phone names itself %s, which is the model code of the %s." % (model, TARGETS[target]["name"])
    elif kind == "physical":
        device["note"] = "A physical phone (%s %s). It is not one of the five DeviceLab models." % (maker, model)
    return device


def parse_xctrace(output):
    """`xcrun xctrace list devices` -> physical iOS devices and simulators."""
    devices, section = [], ""
    for line in output.splitlines():
        line = line.strip()
        if line.startswith("=="):
            section = line.strip("= ").lower()
            continue
        match = re.match(r"^(.*?)(?: \(([0-9][0-9.]*)\))? \(([0-9A-Fa-f-]{20,})\)$", line)
        if not match or not match.group(2):
            continue  # this Mac itself has no iOS version
        name, version, udid = match.group(1).strip(), match.group(2), match.group(3)
        if "simulator" in section:
            continue  # simulators are read from simctl, which knows which ones are running
        if not re.search(r"iphone|ipad|ipod", name, re.I) and "offline" not in section:
            # The name is whatever the owner called the device; keep it, the version decides.
            pass
        devices.append({"id": udid, "platform": "ios", "kind": "physical", "name": name, "os_version": version,
                        "state": "offline" if "offline" in section else "online"})
    return devices


def describe_ios(entry):
    device = {
        "id": entry["id"], "platform": "ios", "kind": entry["kind"], "state": entry["state"],
        "manufacturer": "Apple", "model": entry.get("model", ""), "name": entry.get("name", ""),
        "os_version": entry.get("os_version", ""), "chrome_version": "",
        "connection": "simulator" if entry["kind"] == "simulator" else "usb",
        "advice": "" if entry["state"] == "online" else "Unlock the iPhone, tap Trust, and switch on Settings > Safari > Advanced > Remote Automation.",
        "routes": ["safari"] if entry["state"] == "online" else [],
        "matches_devicelab_device": None,
    }
    if entry["kind"] == "simulator":
        if entry["state"] == "online":
            device["routes"] = ["safari", "touch"]
        device["note"] = "Apple's iOS Simulator (a virtual iPhone on this Mac), not a handset."
    else:
        device["note"] = ("A physical Apple device called \"%s\" with iOS %s. Apple's tools do not tell this bridge the exact model, "
                          "so it cannot confirm that it is an iPhone 8." % (entry.get("name", ""), entry.get("os_version", "")))
        device["advice"] = device["advice"] or "Safari control needs Settings > Safari > Advanced > Remote Automation switched on."
    return device


class Inventory:
    """Keeps an up-to-date list of what is connected, and remembers when things came and went."""

    def __init__(self, tools, runner=run, clock=time.time, reverse_ports=()):
        self.tools, self.run, self.clock = tools, runner, clock
        # Ports of this computer that every Android phone should see as its own "localhost" (adb reverse),
        # so a website running on this computer can be tested on the phone as http://localhost:<port>.
        self.reverse_ports = [int(p) for p in reverse_ports]
        self.lock = threading.Lock()
        self.devices = {}
        self.history = {}
        self.events = []
        self.last_scan = 0.0
        self._props_cache = {}

    def note(self, device_id, message):
        with self.lock:
            self.events.append({"time": round(self.clock(), 1), "device": device_id, "event": message})
            del self.events[:-400]

    def _android(self):
        adb = self.tools.get("adb")
        if not adb:
            return []
        code, out = self.run([adb, "devices", "-l"], 12)
        if code != 0:
            return []
        result = []
        for entry in parse_adb_devices(text_of(out)):
            props, chrome = {}, ""
            if entry["state"] == "device":
                cached = self._props_cache.get(entry["serial"])
                if cached and self.clock() - cached[0] < 60:
                    props, chrome = cached[1], cached[2]
                else:
                    code, got = self.run([adb, "-s", entry["serial"], "shell", "getprop"], 12)
                    props = parse_getprop(text_of(got)) if code == 0 else {}
                    code, got = self.run([adb, "-s", entry["serial"], "shell", "dumpsys", "package", "com.android.chrome"], 12)
                    found = re.search(r"versionName=([0-9.]+)", text_of(got)) if code == 0 else None
                    chrome = found.group(1) if found else ""
                    if props.get("sys.boot_completed") == "1":
                        # A short fingerprint of Android's own system id: two systems never share it. The id itself stays here.
                        code, got = self.run([adb, "-s", entry["serial"], "shell", "settings", "get", "secure", "android_id"], 12)
                        own = text_of(got).strip() if code == 0 else ""
                        props["devicelab.system_fingerprint"] = hashlib.sha256(own.encode()).hexdigest()[:12] if re.match(r"^[0-9a-f]{8,}$", own) else ""
                        self._props_cache[entry["serial"]] = (self.clock(), props, chrome)
            else:
                self._props_cache.pop(entry["serial"], None)
            result.append(describe_android(entry, props, chrome))
        return result

    def _ios(self):
        if sys.platform != "darwin" or not self.tools.get("xcrun"):
            return []
        result = []
        code, out = self.run([self.tools["xcrun"], "simctl", "list", "devices", "booted", "-j"], 20)
        if code == 0:
            try:
                for runtime, sims in json.loads(text_of(out)).get("devices", {}).items():
                    version = runtime.split("iOS-")[-1].replace("-", ".") if "iOS" in runtime else ""
                    for sim in sims:
                        if sim.get("state") == "Booted" and version:
                            result.append(describe_ios({"id": sim["udid"], "kind": "simulator", "state": "online", "name": sim.get("name", ""),
                                                        "model": sim.get("name", ""), "os_version": version}))
            except ValueError:
                pass
        code, out = self.run([self.tools["xcrun"], "xctrace", "list", "devices"], 25)
        if code == 0:
            known = {d["id"] for d in result}
            result += [describe_ios(d) for d in parse_xctrace(text_of(out)) if d["id"] not in known]
        return result

    def scan(self):
        found = {d["id"]: d for d in self._android() + self._ios()}
        now = self.clock()
        changes = []
        with self.lock:
            for device_id, device in found.items():
                past = self.history.setdefault(device_id, {"first_seen": now, "disconnects": 0, "last_state": None, "last_change": now})
                if past["last_state"] != device["state"]:
                    if past["last_state"] is not None:
                        changes.append((device_id, "%s -> %s" % (past["last_state"], device["state"])))
                    else:
                        changes.append((device_id, "found: %s" % device["state"]))
                    if past["last_state"] == "online":
                        past["disconnects"] += 1
                    past["last_state"], past["last_change"] = device["state"], now
                past["last_seen"] = now
            for device_id, past in self.history.items():
                if device_id not in found and past["last_state"] != "gone":
                    if past["last_state"] == "online":
                        past["disconnects"] += 1
                    past["last_state"], past["last_change"] = "gone", now
                    changes.append((device_id, "disconnected"))
            self.devices = found
            self.last_scan = now
        for device_id, message in changes:
            self.note(device_id, message)
            device = found.get(device_id)
            if device and device["platform"] == "android" and device["state"] == "online" and self.reverse_ports and self.tools.get("adb"):
                for port in self.reverse_ports:
                    code, _ = self.run([self.tools["adb"], "-s", device_id, "reverse", "tcp:%d" % port, "tcp:%d" % port], 15)
                    self.note(device_id, "this computer's port %d is %s on the phone as localhost:%d" % (port, "now reachable" if code == 0 else "NOT reachable", port))
        return found

    def listing(self):
        with self.lock:
            out = []
            for device_id, device in self.devices.items():
                past = self.history.get(device_id, {})
                out.append(dict(device, first_seen=round(past.get("first_seen", 0), 1), state_since=round(past.get("last_change", 0), 1),
                                disconnects=past.get("disconnects", 0)))
            gone = [{"id": i, "state": "gone", "state_since": round(p["last_change"], 1), "disconnects": p["disconnects"],
                     "advice": "This phone was connected earlier and is not any more. Plug it in again."}
                    for i, p in self.history.items() if p["last_state"] == "gone"]
            return sorted(out, key=lambda d: d["id"]), gone

    def get(self, device_id):
        with self.lock:
            return self.devices.get(device_id)


# ---------------------------------------------------------------- tying a session to one phone

def bind_capabilities(body, route, device):
    """Rewrites a "new session" request so that it can only ever open the phone of this address.

    Whatever the caller asked for, the serial (or UDID) is the one from the address, and settings
    that would point the driver at another phone, another program or another machine are removed.
    """
    body = dict(body) if isinstance(body, dict) else {}
    body.pop("desiredCapabilities", None)
    capabilities = dict(body.get("capabilities") or {})
    always = dict(capabilities.get("alwaysMatch") or {})
    first = [dict(entry) for entry in (capabilities.get("firstMatch") or []) if isinstance(entry, dict)]
    forbidden = ["appium:udid", "appium:avd", "appium:remoteAdbHost", "appium:adbPort", "appium:systemPort", "appium:deviceName",
                 "safari:deviceUDID", "safari:deviceName", "safari:deviceType", "safari:useSimulator", "safari:platformVersion"]
    for entry in first:
        for key in forbidden + ["goog:chromeOptions", "browserName", "platformName"]:
            entry.pop(key, None)
    if route == "chrome":
        options = dict(always.get("goog:chromeOptions") or {})
        for key in ("debuggerAddress", "binary", "androidDeviceSocket", "androidExecName"):
            options.pop(key, None)
        options["androidDeviceSerial"] = device["id"]
        options.setdefault("androidPackage", "com.android.chrome")
        always["goog:chromeOptions"] = options
        always["browserName"] = "chrome"
        always.pop("platformName", None)
    elif route == "appium":
        for key in forbidden:
            always.pop(key, None)
        always["platformName"] = "Android"
        always["appium:udid"] = device["id"]
        always.setdefault("appium:automationName", "UiAutomator2")
    elif route == "safari":
        for key in forbidden:
            always.pop(key, None)
        always["browserName"] = "safari"
        always["platformName"] = "iOS"
        always["safari:deviceUDID"] = device["id"]
        always["safari:useSimulator"] = device.get("kind") == "simulator"
    elif route == "desktop":
        options = dict(always.get("goog:chromeOptions") or {})
        for key in ("debuggerAddress", "androidDeviceSerial", "androidPackage", "binary"):
            options.pop(key, None)
        always["goog:chromeOptions"] = options
        always["browserName"] = "chrome"
    capabilities["alwaysMatch"] = always
    if first:
        capabilities["firstMatch"] = first
    else:
        capabilities.pop("firstMatch", None)
    body["capabilities"] = capabilities
    return body


def webdriver_error(code, message):
    return {"value": {"error": code, "message": message, "stacktrace": ""}}


# ---------------------------------------------------------------- the driver programs behind the bridge

def free_port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def wait_for_port(port, seconds):
    end = time.time() + seconds
    while time.time() < end:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=1):
                return True
        except OSError:
            time.sleep(0.3)
    return False


class Drivers:
    """Starts chromedriver / safaridriver when first needed. They listen on this computer only."""

    def __init__(self, tools, chromedrivers, appium_url, log_dir, runner=run):
        self.popen = subprocess.Popen
        self.tools, self.appium_url, self.log_dir, self.run = tools, appium_url, log_dir, runner
        self.lock = threading.Lock()
        self.processes = {}
        self.chromedrivers = []  # (major version, path)
        for path in chromedrivers:
            code, out = runner([path, "--version"], 10)
            found = re.search(r"ChromeDriver (\d+)\.", text_of(out))
            if code == 0 and found:
                self.chromedrivers.append((int(found.group(1)), path))
        self.chromedrivers.sort()

    def versions(self):
        return [major for major, _ in self.chromedrivers]

    def pick_chromedriver(self, chrome_version):
        """The driver whose version matches the phone's Chrome (Google's rule: same major version)."""
        if not self.chromedrivers:
            return None, "No chromedriver was given to the bridge. Start it with --chromedriver <path>."
        major = int(chrome_version.split(".")[0]) if chrome_version[:1].isdigit() else None
        if major is None:
            return self.chromedrivers[-1], ""
        for entry in self.chromedrivers:
            if entry[0] == major:
                return entry, ""
        nearest = min(self.chromedrivers, key=lambda entry: abs(entry[0] - major))
        return nearest, ("Chrome on this phone is version %d and the bridge only has chromedriver %s. If the browser does not start, "
                         "download chromedriver %d from Google's Chrome for Testing page and add it with --chromedriver."
                         % (major, ", ".join(str(m) for m, _ in self.chromedrivers), major))

    def _start(self, name, command, port):
        with self.lock:
            running = self.processes.get(name)
            if running and running[0].poll() is None:
                # Another request started it a moment ago: wait until it listens, like the first caller does.
                port = running[1]
            else:
                log = open(os.path.join(self.log_dir, name + ".log"), "ab")
                process = self.popen(command, stdout=log, stderr=subprocess.STDOUT)
                self.processes[name] = (process, port)
        if not wait_for_port(port, 20):
            raise RuntimeError("%s did not start (see %s.log in %s)" % (name, name, self.log_dir))
        return port

    def upstream(self, route, device):
        """Returns (host, port, base path, warning) of the driver that serves this route."""
        if route in ("chrome", "desktop"):
            entry, warning = self.pick_chromedriver(device.get("chrome_version", "") if route == "chrome" else "")
            if entry is None:
                raise RuntimeError(warning)
            major, path = entry
            if route == "desktop" and self.chromedrivers:
                major, path = self.chromedrivers[-1]
            name = "chromedriver-%d" % major
            with self.lock:
                running = self.processes.get(name)
            port = running[1] if running and running[0].poll() is None else free_port()
            return "127.0.0.1", self._start(name, [path, "--port=%d" % port], port), "", warning
        if route == "appium":
            if not self.appium_url:
                raise RuntimeError("No Appium server was given to the bridge. Start Appium on this computer and start the bridge with --appium http://127.0.0.1:4723")
            parsed = urlparse(self.appium_url)
            return parsed.hostname, parsed.port or 80, parsed.path.rstrip("/"), ""
        if route == "safari":
            driver = self.tools.get("safaridriver")
            if not driver:
                raise RuntimeError("Safari can only be controlled on a Mac (Apple's safaridriver).")
            with self.lock:
                running = self.processes.get("safaridriver")
            port = running[1] if running and running[0].poll() is None else free_port()
            return "127.0.0.1", self._start("safaridriver", [driver, "-p", str(port)], port), "", ""
        raise RuntimeError("unknown route")

    def stop(self):
        with self.lock:
            for process, _ in self.processes.values():
                if process.poll() is None:
                    process.terminate()
            self.processes.clear()


class TouchAgents:
    """Real finger and keyboard input for the iOS Simulator, through Apple's own XCUITest.

    The agent (Host/TouchAgent) is a small Apple UI test that stays running inside the simulator and
    listens on this computer only. The bridge builds it once, starts one per simulator with a
    password of its own, and passes on the touch commands that arrive with the bridge key.
    """

    COMMANDS = {"status": "GET", "screenshot": "GET", "tree": "GET", "activate": "POST", "tap": "POST", "press": "POST",
                "swipe": "POST", "type": "POST"}

    def __init__(self, tools, project_dir, build_dir, log_dir, runner=run, spawn=None, minutes=240):
        self.tools, self.project_dir, self.build_dir, self.log_dir, self.run = tools, project_dir, build_dir, log_dir, runner
        self.spawn = spawn or self._spawn
        self.minutes = minutes
        self.lock = threading.Lock()
        self.agents = {}  # udid -> {"state", "port", "token", "process", "problem", "since"}

    def available(self):
        return bool(self.tools.get("xcrun")) and bool(self.project_dir) and os.path.isdir(self.project_dir)

    def _xcodebuild(self):
        return shutil.which("xcodebuild") or "/usr/bin/xcodebuild"

    def _spawn(self, udid, port, token):
        """Builds the agent when needed, then starts it in the simulator. Returns the running process."""
        project = os.path.join(self.project_dir, "TouchAgent.xcodeproj")
        if not os.path.isdir(project):
            code, out = self.run([sys.executable, os.path.join(self.project_dir, "make_project.py")], 60)
            if code != 0:
                raise RuntimeError("The touch agent project could not be made: " + text_of(out)[-200:])
        common = ["-project", project, "-scheme", "TouchAgent", "-destination", "id=" + udid, "-derivedDataPath", self.build_dir]
        marker = os.path.join(self.build_dir, "built-for-" + re.sub(r"[^A-Za-z0-9-]", "", udid))
        if not os.path.exists(marker):
            log = os.path.join(self.log_dir, "touch-agent-build.log")
            with open(log, "ab") as out_file:
                code = subprocess.call([self._xcodebuild(), "build-for-testing"] + common, stdout=out_file, stderr=subprocess.STDOUT)
            if code != 0:
                raise RuntimeError("Xcode could not build the touch agent (see %s)." % log)
            open(marker, "w").close()
        env = dict(os.environ, TEST_RUNNER_DEVICELAB_AGENT_PORT=str(port), TEST_RUNNER_DEVICELAB_AGENT_TOKEN=token,
                   TEST_RUNNER_DEVICELAB_AGENT_MINUTES=str(self.minutes))
        log = open(os.path.join(self.log_dir, "touch-agent-%s.log" % udid[:8]), "ab")
        return subprocess.Popen([self._xcodebuild(), "test-without-building"] + common +
                                ["-only-testing:TouchAgentUITests/DeviceLabTouchAgent/testServe"], stdout=log, stderr=subprocess.STDOUT, env=env)

    def _bring_up(self, udid, entry):
        try:
            entry["process"] = self.spawn(udid, entry["port"], entry["token"])
            end = time.time() + 240
            while time.time() < end:
                if entry["process"].poll() is not None:
                    raise RuntimeError("The touch agent stopped while starting (see the touch-agent log).")
                try:
                    status, _, _ = forward("127.0.0.1", entry["port"], "GET", "/status", None, None, timeout=5, extra_headers={"x-agent-token": entry["token"]})
                    if status == 200:
                        entry["state"] = "ready"
                        return
                except (OSError, http.client.HTTPException):
                    pass
                time.sleep(1)
            raise RuntimeError("The touch agent did not answer within four minutes.")
        except Exception as error:  # reported to the caller, never hidden
            entry["state"], entry["problem"] = "failed", str(error)

    def ensure(self, udid):
        """Returns the agent's entry; starts it in the background when it is not running."""
        if not self.available():
            raise RuntimeError("Native touch needs a Mac with Xcode and the Host/TouchAgent folder next to the bridge.")
        with self.lock:
            entry = self.agents.get(udid)
            if entry and entry["state"] == "ready" and entry["process"] is not None and entry["process"].poll() is not None:
                entry = None  # it ended (its time ran out, or the simulator was shut down)
            if entry is None or (entry["state"] == "failed" and time.time() - entry["since"] > 5):
                entry = {"state": "starting", "port": free_port(), "token": secrets.token_urlsafe(24), "process": None, "problem": "", "since": time.time()}
                self.agents[udid] = entry
                threading.Thread(target=self._bring_up, args=(udid, entry), daemon=True).start()
            return entry

    def stop(self, udid):
        with self.lock:
            entry = self.agents.pop(udid, None)
        if not entry:
            return False
        try:
            forward("127.0.0.1", entry["port"], "POST", "/stop", b"{}", None, timeout=5, extra_headers={"x-agent-token": entry["token"]})
        except (OSError, http.client.HTTPException):
            pass
        process = entry.get("process")
        if process is not None:
            try:
                process.wait(10)
            except Exception:
                process.terminate()
        return True

    def stop_all(self):
        for udid in list(self.agents):
            self.stop(udid)


def machine_memory():
    """(total MB, available MB) of this computer, or (None, None) where it cannot be read (Linux only)."""
    try:
        with open("/proc/meminfo") as handle:
            values = {line.split(":")[0]: int(line.split()[1]) // 1024 for line in handle if ":" in line and line.split()[1].isdigit()}
        return values.get("MemTotal"), values.get("MemAvailable")
    except (OSError, ValueError, IndexError):
        return None, None


class Emulators:
    """Starts and stops Android emulators that exist on this computer (never more than the limit).

    A further emulator is also refused when the computer's free memory would not hold it: a machine that
    runs out of memory stops answering altogether, which helps nobody.
    """

    def __init__(self, tools, limit, headless, log_dir, runner=run, reserve_mb=1200, memory=machine_memory):
        self.tools, self.limit, self.headless, self.log_dir, self.run = tools, limit, headless, log_dir, runner
        self.reserve_mb, self.memory = reserve_mb, memory
        self.lock = threading.Lock()
        self.running = {}  # avd name -> (process, port)

    def available(self):
        emulator = self.tools.get("emulator")
        if not emulator:
            return []
        code, out = self.run([emulator, "-list-avds"], 20)
        return [line.strip() for line in text_of(out).splitlines() if re.match(r"^[A-Za-z0-9._-]+$", line.strip())] if code == 0 else []

    def status(self):
        with self.lock:
            live = {name: port for name, (process, port) in self.running.items() if process.poll() is None}
        total, free = self.memory()
        return {"limit": self.limit, "machine": {"processor_cores": os.cpu_count(), "memory_mb": total, "memory_free_mb": free}, "available": self.available(), "started_by_bridge": [{"avd": n, "serial": "emulator-%d" % p} for n, p in sorted(live.items())]}

    def start(self, name, memory_mb=None, cores=None):
        emulator = self.tools.get("emulator")
        if not emulator:
            raise RuntimeError("The Android emulator program was not found on this computer (set ANDROID_HOME).")
        if name not in self.available():
            raise RuntimeError("There is no emulator called %s on this computer." % name)
        with self.lock:
            live = {n: v for n, v in self.running.items() if v[0].poll() is None}
            if name in live:
                return "emulator-%d" % live[name][1]
            if len(live) >= self.limit:
                raise RuntimeError("The limit of %d emulators at once is reached (change it with --max-emulators)." % self.limit)
            _, available = self.memory()
            needed = int(memory_mb or 2048) + self.reserve_mb
            if available is not None and available < needed:
                raise RuntimeError("Not enough free memory for another emulator: %d MB are free and it needs about %d MB (%d running now). "
                                   "This computer's capacity is reached." % (available, needed, len(live)))
            used = {port for _, port in live.values()}
            port = next(p for p in range(5554, 5680, 2) if p not in used and not self._port_busy(p))
            command = [emulator, "-avd", name, "-port", str(port), "-no-snapshot", "-no-boot-anim", "-no-audio", "-no-metrics"]
            if self.headless:
                command += ["-no-window", "-gpu", "swiftshader_indirect"]
            if memory_mb:
                command += ["-memory", str(int(memory_mb))]
            if cores:
                command += ["-cores", str(max(1, min(int(cores), 8)))]
            log = open(os.path.join(self.log_dir, "emulator-%s.log" % name), "ab")
            self.running[name] = (subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT), port)
            return "emulator-%d" % port

    @staticmethod
    def _port_busy(port):
        with socket.socket() as probe:
            return probe.connect_ex(("127.0.0.1", port + 1)) == 0

    def stop(self, name):
        with self.lock:
            entry = self.running.pop(name, None)
        if not entry:
            raise RuntimeError("The bridge did not start an emulator called %s." % name)
        adb = self.tools.get("adb")
        if adb:
            self.run([adb, "-s", "emulator-%d" % entry[1], "emu", "kill"], 15)
        try:
            entry[0].wait(20)
        except subprocess.TimeoutExpired:
            entry[0].terminate()

    def stop_all(self):
        for name in list(self.running):
            try:
                self.stop(name)
            except RuntimeError:
                pass


# ---------------------------------------------------------------- the bridge itself

class TrafficRecorder:
    """A recording proxy on this computer, for browsers that keep no network log of their own (Safari).

    When the Mac's web proxy points here, every request Safari sends (on the Mac and in the iOS Simulator)
    passes through and is written down: method, address, status code, size, redirect target, start and end.
    Encrypted (https) connections are passed on unread: only their host, port and timing are known.
    It listens on this computer only (127.0.0.1) and its records are given out only with the bridge key.
    """
    HOP_HEADERS = ("proxy-connection", "connection", "keep-alive", "proxy-authorization")

    def __init__(self, names=None, limit=4000, clock=time.time):
        self.names = dict(names or {})   # name -> address, for a test website on this computer
        self.limit, self.clock = limit, clock
        self.lock = threading.Lock()
        self.entries = []                # newest last; each has a "seq"
        self.next_seq = 1
        self.port = 0
        self.server = None

    def add(self, entry):
        with self.lock:
            entry["seq"] = self.next_seq
            self.next_seq += 1
            self.entries.append(entry)
            if len(self.entries) > self.limit:
                del self.entries[:len(self.entries) - self.limit]
        return entry

    def since(self, seq):
        with self.lock:
            return [dict(e) for e in self.entries if e["seq"] > seq], self.next_seq - 1

    def clear(self):
        with self.lock:
            self.entries = []

    def start(self, port):
        recorder = self

        class Proxy(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, fmt, *args):
                pass

            def relay(self):
                parts = urlsplit(self.path)
                if not parts.hostname:
                    return self.send_error(400, "This is a proxy: it needs a full address.")
                length = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(length) if length else None
                entry = {"started": recorder.clock(), "method": self.command, "url": self.path[:2000], "via": "proxy"}
                try:
                    status, reason, headers, data = recorder.fetch(parts.hostname, parts.port or 80, self.command,
                                                                   (parts.path or "/") + ("?" + parts.query if parts.query else ""), body, self.headers, entry)
                    self.send_response_only(status, reason)
                    for key, value in headers:
                        self.send_header(key, value)
                    self.send_header("Content-Length", str(len(data)))
                    self.end_headers()
                    if self.command != "HEAD":
                        self.wfile.write(data)
                except Exception as error:  # noqa: BLE001 - the failure is the record
                    entry["failure"] = failure_text(error)
                    try:
                        self.send_error(502, "DeviceLab recording proxy: " + entry["failure"][:100])
                    except OSError:
                        pass
                entry["ended"] = recorder.clock()
                recorder.add(entry)

            do_GET = do_POST = do_HEAD = do_PUT = do_DELETE = do_OPTIONS = do_PATCH = relay

            def do_CONNECT(self):
                host, _, port = self.path.rpartition(":")
                host = host.strip("[]")
                entry = {"started": recorder.clock(), "method": "CONNECT", "url": self.path[:300], "via": "proxy tunnel", "encrypted": True}
                try:
                    port = int(port)
                    self.send_response_only(200, "Connection Established")
                    self.end_headers()
                    self.wfile.flush()
                    first = self.rfile.peek(1)[:1]
                    if first and first != b"\x16":
                        # Plain HTTP inside the tunnel (Safari on iOS tunnels even plain http): read like a normal request.
                        return self.plain_in_tunnel(host, port)
                    upstream = socket.create_connection((recorder.names.get(host, host), port), timeout=30)
                    try:
                        passed = 0
                        pending = self.rfile.read1(65536) if first else b""
                        if pending:
                            upstream.sendall(pending)
                        while True:
                            ready, _, _ = select.select([self.connection, upstream], [], [], 120)
                            if not ready:
                                break
                            done = False
                            for s in ready:
                                data = s.recv(65536)
                                if not data:
                                    done = True
                                    break
                                (upstream if s is self.connection else self.connection).sendall(data)
                                passed += len(data)
                            if done:
                                break
                        entry["bytes"] = passed
                    finally:
                        upstream.close()
                except Exception as error:  # noqa: BLE001
                    entry["failure"] = failure_text(error)
                entry["ended"] = recorder.clock()
                recorder.add(entry)
                self.close_connection = True

            def plain_in_tunnel(self, host, port):
                self.close_connection = True
                while True:
                    line = self.rfile.readline(65537)
                    if not line:
                        return
                    if not line.strip():
                        continue
                    method, target, _ = (line.decode("latin1").split(" ", 2) + ["", ""])[:3]
                    headers = http.client.parse_headers(self.rfile)
                    length = int(headers.get("Content-Length") or 0)
                    body = self.rfile.read(length) if length else None
                    shown = host if port == 80 else "%s:%d" % (host, port)
                    entry = {"started": recorder.clock(), "method": method, "url": ("http://%s%s" % (shown, target))[:2000], "via": "proxy tunnel, plain http"}
                    try:
                        status, reason, out_headers, data = recorder.fetch(host, port, method, target, body, headers, entry)
                        out = ["HTTP/1.1 %d %s" % (status, reason)] + ["%s: %s" % pair for pair in out_headers]
                        out += ["Content-Length: %d" % len(data), "Connection: keep-alive", "", ""]
                        self.wfile.write("\r\n".join(out).encode("latin1") + (data if method != "HEAD" else b""))
                        self.wfile.flush()
                    except Exception as error:  # noqa: BLE001
                        entry["failure"] = failure_text(error)
                        entry["ended"] = recorder.clock()
                        recorder.add(entry)
                        return
                    entry["ended"] = recorder.clock()
                    recorder.add(entry)

        self.server = ThreadingHTTPServer(("127.0.0.1", port), Proxy)
        self.server.daemon_threads = True
        self.port = self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        return self.port

    def fetch(self, host, port, method, target, body, headers, entry):
        """Sends one request on, unchanged, and notes what came back."""
        upstream = http.client.HTTPConnection(self.names.get(host, host), port, timeout=120)
        try:
            passed = {k: v for k, v in headers.items() if k.lower() not in self.HOP_HEADERS}
            upstream.request(method, target, body, passed)
            response = upstream.getresponse()
            data = response.read()
            entry.update(status=response.status, bytes=len(data))
            if response.getheader("Location"):
                entry["location"] = response.getheader("Location")[:2000]
            if response.getheader("Content-Type"):
                entry["content_type"] = response.getheader("Content-Type")[:120]
            kept = [(k, v) for k, v in response.getheaders() if k.lower() not in ("transfer-encoding", "connection", "keep-alive", "content-length")]
            return response.status, response.reason, kept, data
        finally:
            upstream.close()

    def stop(self):
        if self.server:
            self.server.shutdown()
            self.server.server_close()
            self.server = None

    def system_proxy(self, runner=None):
        """Whether this Mac sends its web traffic here: "on", "off", or "unknown" (not a Mac)."""
        if sys.platform != "darwin" and runner is None:
            return "unknown"
        try:
            code, out = (runner or run)(["scutil", "--proxy"], 10)
        except Exception:  # noqa: BLE001
            return "unknown"
        if code != 0:
            return "unknown"
        return "on" if proxy_points_here(text_of(out), self.port) else "off"



# ---------------------------------------------------------------- the screen of a virtual phone

def display_commands(asked):
    """What `adb shell` runs to give a virtual phone a profile's screen, or to put its own screen back.
    Returns (problem, commands). Only numbers in sensible ranges are accepted."""
    if not isinstance(asked, dict):
        return "Send width, height and density, or reset.", []
    if asked.get("reset") is True:
        return None, [["wm", "size", "reset"], ["wm", "density", "reset"]]
    values = []
    for name, low, high in (("width", 240, 4000), ("height", 320, 6000), ("density", 72, 800)):
        value = asked.get(name)
        if isinstance(value, bool) or not isinstance(value, (int, float)) or int(value) != value or not (low <= value <= high):
            return "%s must be a whole number from %d to %d." % (name, low, high), []
        values.append(int(value))
    width, height, density = values
    return None, [["wm", "size", "%dx%d" % (width, height)], ["wm", "density", str(density)]]


def parse_display(size_text, density_text):
    """Reads what Android itself reports (`wm size`, `wm density`). The override, when there is one, is what apps use."""
    def pair(label, text):
        found = re.search(label + r" size:\s*(\d+)x(\d+)", text)
        return [int(found.group(1)), int(found.group(2))] if found else None

    def number(label, text):
        found = re.search(label + r" density:\s*(\d+)", text)
        return int(found.group(1)) if found else None

    physical, override = pair("Physical", size_text), pair("Override", size_text)
    physical_density, override_density = number("Physical", density_text), number("Override", density_text)
    size = override or physical
    density = override_density or physical_density
    result = {"physical_size": physical, "physical_density": physical_density, "size": size, "density": density,
              "changed": bool(override or override_density)}
    if size and density:
        ratio = density / 160.0
        result["pixel_ratio"] = round(ratio, 4)
        result["css_screen"] = [round(size[0] / ratio), round(size[1] / ratio)]
    return result


def failure_text(error):
    if isinstance(error, ConnectionRefusedError):
        return "connection refused"
    if isinstance(error, socket.gaierror):
        return "the name was not found"
    if isinstance(error, (socket.timeout, TimeoutError)):
        return "no answer in time"
    return ("%s: %s" % (type(error).__name__, error))[:200]


def proxy_points_here(scutil_text, port):
    """Reads `scutil --proxy`: is the plain-http web proxy switched on and set to 127.0.0.1:<port>?"""
    values = {}
    for line in scutil_text.splitlines():
        key, _, value = line.partition(" : ")
        values[key.strip()] = value.strip()
    return values.get("HTTPEnable") == "1" and values.get("HTTPProxy") in ("127.0.0.1", "localhost") and values.get("HTTPPort") == str(port)


def network_services(runner=run):
    code, out = runner(["networksetup", "-listallnetworkservices"], 20)
    if code != 0:
        return []
    return [line.strip() for line in text_of(out).splitlines()[1:] if line.strip() and not line.startswith("*")]


def system_proxy_commands(state, port, services):
    """The exact Apple networksetup commands that switch the Mac's web proxy to the recorder, or off again."""
    commands = []
    for service in services:
        if state == "on":
            commands.append(["networksetup", "-setwebproxy", service, "127.0.0.1", str(port)])
            commands.append(["networksetup", "-setsecurewebproxy", service, "127.0.0.1", str(port)])
        else:
            commands.append(["networksetup", "-setwebproxystate", service, "off"])
            commands.append(["networksetup", "-setsecurewebproxystate", service, "off"])
    return commands


def system_proxy(args):
    """`system-proxy on|off`: points this Mac's web proxy at the recorder, or switches it off again."""
    if sys.platform != "darwin":
        sys.exit("This only works on a Mac (it uses Apple's networksetup).")
    state = args.state or "on"
    services = network_services()
    if not services:
        sys.exit("No network service was found (networksetup -listallnetworkservices).")
    for command in system_proxy_commands(state, args.record_proxy or 8899, services):
        code, out = run(command, 20)
        print("%s  ->  %s" % (" ".join(command), "done" if code == 0 else "FAILED: " + text_of(out)[-200:]))
        if code != 0:
            sys.exit("macOS refused. Start this command with sudo.")
    print("The Mac's web proxy is now %s. %s" % (state, "Switch it off again with: system-proxy off" if state == "on" else ""))


class Bridge:
    def __init__(self, key, inventory, drivers, emulators, tls=False, allow_any_address=False, clock=time.time):
        self.key_digest = hashlib.sha256(key.encode()).digest()
        self.inventory, self.drivers, self.emulators = inventory, drivers, emulators
        self.tls, self.allow_any_address, self.clock = tls, allow_any_address, clock
        self.touch = None  # TouchAgents, on a Mac with Xcode
        self.recorder = None  # TrafficRecorder, when started with --record-proxy
        self.lock = threading.Lock()
        self.sessions = {}   # session id -> {"device", "route", "since", "upstream"}
        self.failures = {}   # client address -> [times of wrong keys]
        self.started = clock()
        self.busy_wait = 3.0  # seconds between tries when a driver still holds a phone for a session that is gone

    # --- who may talk to the bridge
    def address_allowed(self, address):
        if self.allow_any_address:
            return True
        try:
            ip = ipaddress.ip_address(address.split("%")[0])
        except ValueError:
            return False
        if getattr(ip, "ipv4_mapped", None):
            ip = ip.ipv4_mapped
        return ip.is_loopback or ip.is_private or ip.is_link_local

    def locked_out(self, address):
        now = self.clock()
        with self.lock:
            recent = [t for t in self.failures.get(address, []) if now - t < 60]
            self.failures[address] = recent
            return len(recent) >= 8

    def check_key(self, header, address):
        ok = False
        if header and header.startswith("Basic "):
            try:
                _, _, given = base64.b64decode(header[6:]).decode("utf-8", "replace").partition(":")
                ok = hmac.compare_digest(hashlib.sha256(given.encode()).digest(), self.key_digest)
            except Exception:  # noqa: BLE001 - any broken header is simply a wrong key
                ok = False
        elif header and header.startswith("Bearer "):
            ok = hmac.compare_digest(hashlib.sha256(header[7:].strip().encode()).digest(), self.key_digest)
        if not ok:
            with self.lock:
                self.failures.setdefault(address, []).append(self.clock())
        return ok

    # --- sessions
    def session_owner(self, session_id):
        with self.lock:
            return self.sessions.get(session_id)

    def sessions_of(self, device_id, route=None):
        with self.lock:
            return [sid for sid, s in self.sessions.items() if s["device"] == device_id and (route is None or s["route"] == route)]

    def remember_session(self, session_id, device_id, route, upstream):
        with self.lock:
            self.sessions[session_id] = {"device": device_id, "route": route, "since": round(self.clock(), 1), "upstream": upstream}
        self.inventory.note(device_id, "%s session %s… opened" % (route, session_id[:8]))

    def forget_session(self, session_id, why="closed"):
        with self.lock:
            gone = self.sessions.pop(session_id, None)
        if gone:
            self.inventory.note(gone["device"], "%s session %s… %s" % (gone["route"], session_id[:8], why))

    def info(self):
        devices, gone = self.inventory.listing()
        with self.lock:
            open_sessions = [{"device": s["device"], "route": s["route"], "since": s["since"], "session": sid[:8] + "…"} for sid, s in self.sessions.items()]
        return {"name": "DeviceLab Bridge", "version": VERSION, "computer": sys.platform, "encrypted": self.tls,
                "chromedriver_versions": self.drivers.versions(), "appium": bool(self.drivers.appium_url),
                "safari": bool(self.drivers.tools.get("safaridriver")), "adb": bool(self.inventory.tools.get("adb")),
                "native_touch": bool(self.touch and self.touch.available()),
                "traffic_recorder": {"port": self.recorder.port, "system_proxy": self.recorder.system_proxy()} if self.recorder else None,
                "online": {"android_physical": sum(1 for d in devices if d["platform"] == "android" and d["kind"] == "physical" and d["state"] == "online"),
                           "android_emulators": sum(1 for d in devices if d["kind"] == "emulator" and d["state"] == "online"),
                           "ios_physical": sum(1 for d in devices if d["platform"] == "ios" and d["kind"] == "physical" and d["state"] == "online"),
                           "ios_simulators": sum(1 for d in devices if d["kind"] == "simulator" and d["state"] == "online")},
                "open_sessions": open_sessions, "emulators": self.emulators.status() if self.emulators else None,
                "uptime_seconds": int(self.clock() - self.started)}


def forward(host, port, method, path, body, content_type, timeout=310, extra_headers=None):
    connection = http.client.HTTPConnection(host, port, timeout=timeout)
    try:
        headers = {"Accept": "application/json", "Host": "%s:%d" % (host, port)}
        headers.update(extra_headers or {})
        if body is not None:
            headers["Content-Type"] = content_type or "application/json; charset=utf-8"
            headers["Content-Length"] = str(len(body))
        connection.request(method, path, body=body, headers=headers)
        answer = connection.getresponse()
        return answer.status, answer.getheader("Content-Type", "application/json"), answer.read()
    finally:
        connection.close()


def make_handler(bridge):
    class Handler(BaseHTTPRequestHandler):
        server_version = "DeviceLabBridge/" + VERSION
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):  # never print headers (they hold the key)
            pass

        def reply(self, status, payload, content_type="application/json; charset=utf-8", extra=None):
            data = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            for name, value in (extra or {}).items():
                self.send_header(name, value)
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(data)
            sys.stdout.write("%s %s %s %s -> %d\n" % (time.strftime("%H:%M:%S"), self.client_address[0], self.command, urlparse(self.path).path[:120], status))
            sys.stdout.flush()

        def handle_any(self):
            address = self.client_address[0]
            length = int(self.headers.get("Content-Length") or 0)
            if length > ELEMENT_LIMIT:
                return self.reply(413, webdriver_error("unknown error", "The request is too large."))
            body = self.rfile.read(length) if length else None
            path = urlparse(self.path).path
            if not bridge.address_allowed(address):
                return self.reply(403, webdriver_error("unknown error", "The bridge only answers devices on your own network."))
            if path in ("/status", "/bridge/status") and self.command == "GET":
                # Says only that a bridge is here. Everything else needs the key.
                return self.reply(200, {"value": {"ready": True, "message": "DeviceLab Bridge %s" % VERSION}})
            if bridge.locked_out(address):
                return self.reply(429, webdriver_error("unknown error", "Too many wrong keys from this address. Wait a minute."), extra={"Retry-After": "60"})
            if not bridge.check_key(self.headers.get("Authorization"), address):
                return self.reply(401, webdriver_error("unknown error", "The bridge key is missing or wrong."), extra={"WWW-Authenticate": 'Basic realm="DeviceLab Bridge"'})
            try:
                if path.startswith("/bridge/"):
                    return self.bridge_api(path, body)
                if path.startswith("/d/"):
                    return self.device_route(path, body)
                return self.reply(404, webdriver_error("unknown command", "Not a bridge address."))
            except RuntimeError as error:
                return self.reply(500, webdriver_error("unknown error", str(error)))
            except (OSError, http.client.HTTPException) as error:
                return self.reply(502, webdriver_error("unknown error", "The driver program behind the bridge did not answer: %s" % error))

        do_GET = do_POST = do_DELETE = handle_any

        # --- the bridge's own questions
        def bridge_api(self, path, body):
            parts = [p for p in path.split("/") if p][1:]
            if parts == ["info"]:
                return self.reply(200, bridge.info())
            if parts == ["devices"]:
                if bridge.clock() - bridge.inventory.last_scan > 2:
                    bridge.inventory.scan()
                devices, gone = bridge.inventory.listing()
                for device in devices:
                    device["open_sessions"] = len(bridge.sessions_of(device["id"]))
                    if device.get("platform") == "android" and device["state"] == "online":
                        _, warning = bridge.drivers.pick_chromedriver(device.get("chrome_version", ""))
                        if warning:
                            device["driver_note"] = warning
                return self.reply(200, {"devices": devices, "no_longer_connected": gone, "scanned_at": round(bridge.inventory.last_scan, 1)})
            if parts == ["traffic"]:
                if not bridge.recorder:
                    return self.reply(200, {"recording": False, "entries": [], "next": 0,
                                            "how": "Start the bridge with --record-proxy, then point the Mac's web proxy at it (system-proxy on)."})
                query = parse_qs(urlparse(self.path).query)
                if self.command == "DELETE":
                    bridge.recorder.clear()
                try:
                    since = int((query.get("since") or ["0"])[0])
                except ValueError:
                    since = 0
                entries, newest = bridge.recorder.since(since)
                return self.reply(200, {"recording": True, "port": bridge.recorder.port, "system_proxy": bridge.recorder.system_proxy(),
                                        "entries": entries[-1500:], "next": newest,
                                        "limits": ["Encrypted (https) requests pass through unread: only host, port, start and end are known.",
                                                   "Everything this computer sends through its web proxy is listed, not only the tested page."]})
            if parts == ["events"]:
                with bridge.inventory.lock:
                    return self.reply(200, {"events": bridge.inventory.events[-200:]})
            if parts[:1] == ["emulators"] and bridge.emulators:
                if len(parts) == 1 and self.command == "GET":
                    return self.reply(200, bridge.emulators.status())
                if len(parts) == 3 and self.command == "POST" and ID_PATTERN.match(parts[1]):
                    if parts[2] == "start":
                        asked = json.loads(body or b"{}") if body else {}
                        return self.reply(200, {"serial": bridge.emulators.start(parts[1], asked.get("memory_mb"), asked.get("cores"))})
                    if parts[2] == "stop":
                        bridge.emulators.stop(parts[1])
                        return self.reply(200, {"stopped": parts[1]})
            if len(parts) >= 2 and parts[0] == "devices" and ID_PATTERN.match(parts[1]):
                device = bridge.inventory.get(parts[1])
                if device is None:
                    bridge.inventory.scan()
                    device = bridge.inventory.get(parts[1])
                if device is None:
                    return self.reply(404, webdriver_error("unknown error", "No phone with the serial %s is connected to this computer." % parts[1]))
                action = parts[2] if len(parts) > 2 else ""
                if action == "":
                    return self.reply(200, dict(device, open_sessions=len(bridge.sessions_of(device["id"]))))
                if action == "screenshot" and self.command == "GET":
                    return self.screenshot(device)
                if action == "reconnect" and self.command == "POST":
                    return self.reconnect(device)
                if action == "display" and self.command in ("GET", "POST") and device["platform"] == "android":
                    return self.display(device, body)
                if action == "log" and self.command == "GET" and device["platform"] == "android":
                    code, out = bridge.inventory.run([bridge.inventory.tools["adb"], "-s", device["id"], "logcat", "-d", "-t", "200"], 20)
                    return self.reply(200 if code == 0 else 500, out, "text/plain; charset=utf-8")
            return self.reply(404, webdriver_error("unknown command", "The bridge has no such question."))

        def display(self, device, body):
            """The screen size and density Android itself reports; on a virtual phone, POST sets them to a profile's."""
            adb = bridge.inventory.tools.get("adb")
            if not adb:
                return self.reply(501, webdriver_error("unsupported operation", "adb is not installed on this computer."))
            if device["state"] != "online":
                return self.reply(503, webdriver_error("device disconnected", "The phone is %s. %s" % (device["state"], device.get("advice", ""))))
            if self.command == "POST":
                if device["kind"] != "emulator":
                    return self.reply(409, webdriver_error("unsupported operation",
                                      "This is a physical phone: its screen is genuine and the bridge does not change it. "
                                      "Screen sizes are set only on virtual phones (Android emulators)."))
                try:
                    asked = json.loads(body or b"{}")
                except ValueError:
                    asked = None
                problem, commands = display_commands(asked)
                if problem:
                    return self.reply(400, webdriver_error("invalid argument", problem))
                for command in commands:
                    code, out = bridge.inventory.run([adb, "-s", device["id"], "shell"] + command, 20)
                    if code != 0:
                        return self.reply(500, webdriver_error("unknown error", "Android refused '%s': %s" % (" ".join(command), text_of(out)[:200])))
                bridge.inventory.note(device["id"], "screen set to %s" % ("its own" if asked.get("reset") else "%sx%s px, density %s" % (asked["width"], asked["height"], asked["density"])))
            code_size, size = bridge.inventory.run([adb, "-s", device["id"], "shell", "wm", "size"], 20)
            code_density, density = bridge.inventory.run([adb, "-s", device["id"], "shell", "wm", "density"], 20)
            if code_size != 0 or code_density != 0:
                return self.reply(500, webdriver_error("unknown error", "Android did not report its screen: %s" % text_of(size + density)[:200]))
            answer = parse_display(text_of(size), text_of(density))
            answer["device"] = device["id"]
            answer["kind"] = device["kind"]
            answer["source"] = "Android's own window manager (wm size, wm density)"
            answer["note"] = ("A virtual phone: the screen size and density are settings of the Android system, not a physical panel."
                              if device["kind"] == "emulator" else "A physical phone: this is its own screen.")
            return self.reply(200, answer)

        def screenshot(self, device):
            tools = bridge.inventory.tools
            if device["state"] != "online":
                return self.reply(503, webdriver_error("device disconnected", "The phone is %s. %s" % (device["state"], device.get("advice", ""))))
            if device["platform"] == "android":
                code, out = bridge.inventory.run([tools["adb"], "-s", device["id"], "exec-out", "screencap", "-p"], 30)
            elif device["kind"] == "simulator":
                code, out = bridge.inventory.run([tools["xcrun"], "simctl", "io", device["id"], "screenshot", "--type=png", "-"], 30)
            else:
                return self.reply(501, webdriver_error("unsupported operation", "Apple gives no screen picture of a physical iPhone to this bridge. Use the screenshot of its Safari session."))
            if code != 0 or not out.startswith(b"\x89PNG"):
                return self.reply(500, webdriver_error("unknown error", "The phone returned no screen picture."))
            return self.reply(200, out, "image/png")

        def reconnect(self, device):
            adb = bridge.inventory.tools.get("adb")
            if device["platform"] == "android" and adb:
                bridge.inventory.run([adb, "reconnect", "offline"], 15)
                bridge.inventory.run([adb, "-s", device["id"], "wait-for-device"], 20)
            bridge.inventory._props_cache.pop(device["id"], None)
            bridge.inventory.scan()
            fresh = bridge.inventory.get(device["id"])
            return self.reply(200, fresh or {"id": device["id"], "state": "gone"})

        # --- /d/<serial>/<route>/<webdriver command>
        def device_route(self, path, body):
            parts = path.split("/", 4)  # '', 'd', id, route, rest
            if len(parts) < 4 or not ID_PATTERN.match(parts[2]):
                return self.reply(404, webdriver_error("unknown command", "Use /d/<serial>/chrome, /d/<serial>/appium or /d/<serial>/safari."))
            device_id, route = parts[2], parts[3]
            rest = "/" + parts[4] if len(parts) > 4 else "/"
            if device_id == "this-computer" and route == "desktop":
                device = {"id": "this-computer", "platform": "desktop", "kind": "computer", "state": "online", "routes": ["desktop"], "chrome_version": ""}
            else:
                device = bridge.inventory.get(device_id)
                if device is None:
                    bridge.inventory.scan()
                    device = bridge.inventory.get(device_id)
            if device is None:
                return self.reply(404, webdriver_error("device disconnected", "No phone with the serial %s is connected to this computer." % device_id))
            if route == "touch":
                return self.touch_route(device, rest, body)
            stream_match = re.match(r"^/events/([^/]+)$", rest)
            if stream_match and self.command == "GET":
                return self.event_stream(device_id, route, stream_match.group(1))
            if route not in ("chrome", "appium", "safari", "desktop") or (device["state"] == "online" and route not in device["routes"]):
                return self.reply(404, webdriver_error("unknown command", "This phone has no \"%s\" route. It offers: %s." % (route, ", ".join(device.get("routes", [])) or "nothing while it is " + device["state"])))
            if device["state"] != "online":
                for session_id in bridge.sessions_of(device_id):
                    bridge.forget_session(session_id, "lost: the phone is " + device["state"])
                return self.reply(503, webdriver_error("device disconnected", "The phone %s is %s. %s" % (device_id, device["state"], device.get("advice", ""))))
            if rest == "/status":
                return self.reply(200, {"value": {"ready": True, "message": "DeviceLab Bridge: %s %s (%s)" % (device.get("manufacturer", ""), device.get("model", ""), device["kind"])}})

            session_match = re.match(r"^/session/([^/]+)(/.*)?$", rest)
            creating = rest == "/session" and self.command == "POST"
            if session_match:
                owner = bridge.session_owner(session_match.group(1))
                if owner is None or owner["device"] != device_id or owner["route"] != route:
                    return self.reply(404, webdriver_error("invalid session id", "This session does not belong to the phone %s." % device_id))
            elif not creating:
                return self.reply(404, webdriver_error("unknown command", "Only session commands pass through the bridge."))

            host, port, base, warning = bridge.drivers.upstream(route, device)
            if creating:
                # One browser session per phone and route: a stale one is closed first.
                for old in bridge.sessions_of(device_id, route):
                    try:
                        forward(host, port, "DELETE", base + "/session/" + old, None, None, timeout=20)
                    except (OSError, http.client.HTTPException):
                        pass
                    bridge.forget_session(old, "replaced by a new session")
                try:
                    asked = json.loads(body or b"{}")
                except ValueError:
                    return self.reply(400, webdriver_error("invalid argument", "The request is not JSON."))
                body = json.dumps(bind_capabilities(asked, route, device)).encode()
            status, content_type, data = forward(host, port, self.command, base + rest, body, self.headers.get("Content-Type"))
            # A phone that was unplugged (or an emulator that was stopped) and came back: ChromeDriver can still hold it
            # for the session that died with it for a few seconds ("Device ... is already in use"). Wait and try again.
            tries = 0
            while creating and route == "chrome" and status >= 500 and b"already in use" in data and tries < 4:
                tries += 1
                bridge.inventory.note(device_id, "the driver still holds the phone for an old session; try %d again in %.0f s" % (tries + 1, bridge.busy_wait))
                time.sleep(bridge.busy_wait)
                status, content_type, data = forward(host, port, self.command, base + rest, body, self.headers.get("Content-Type"))
            if creating and 200 <= status < 300:
                try:
                    value = json.loads(data).get("value") or {}
                    session_id = value.get("sessionId")
                except ValueError:
                    session_id = None
                if session_id:
                    bridge.remember_session(session_id, device_id, route, (host, port, base))
                    stream = (value.get("capabilities") or {}).get("webSocketUrl")
                    if isinstance(stream, str):
                        # The driver's live event stream is on this computer only. The bridge passes it on under its own address.
                        target = urlparse(stream)
                        if target.hostname in ("127.0.0.1", "localhost", "::1") and target.port:
                            with bridge.lock:
                                bridge.sessions[session_id]["stream"] = (target.hostname, target.port, target.path or "/")
                            answer_body = json.loads(data)
                            answer_body["value"]["capabilities"]["webSocketUrl"] = "%s://%s/d/%s/%s/events/%s" % (
                                "wss" if bridge.tls else "ws", self.headers.get("Host", "127.0.0.1"), device_id, route, session_id)
                            data = json.dumps(answer_body).encode()
            elif creating:
                bridge.inventory.note(device_id, "%s session could not start (HTTP %d)%s" % (route, status, "; " + warning if warning else ""))
            if session_match and self.command == "DELETE" and not session_match.group(2):
                bridge.forget_session(session_match.group(1))
            return self.reply(status, data, content_type)

        # --- /d/<id>/<route>/events/<session>: the driver's live event stream (a WebSocket), passed on unchanged
        def event_stream(self, device_id, route, session_id):
            owner = bridge.session_owner(session_id)
            if owner is None or owner["device"] != device_id or owner["route"] != route:
                return self.reply(404, webdriver_error("invalid session id", "This session does not belong to the phone %s." % device_id))
            target = owner.get("stream")
            if not target:
                return self.reply(404, webdriver_error("unknown command", "The driver offered no event stream for this session."))
            if self.headers.get("Upgrade", "").lower() != "websocket" or not self.headers.get("Sec-WebSocket-Key"):
                return self.reply(400, webdriver_error("invalid argument", "This address only speaks WebSocket."))
            host, port, path = target
            try:
                upstream = socket.create_connection((host, port), timeout=10)
            except OSError as error:
                return self.reply(502, webdriver_error("unknown error", "The driver's event stream did not answer: %s" % error))
            lines = ["GET %s HTTP/1.1" % path, "Host: %s:%d" % (host, port), "Upgrade: websocket", "Connection: Upgrade",
                     "Sec-WebSocket-Key: " + self.headers["Sec-WebSocket-Key"], "Sec-WebSocket-Version: " + self.headers.get("Sec-WebSocket-Version", "13")]
            if self.headers.get("Sec-WebSocket-Protocol"):
                lines.append("Sec-WebSocket-Protocol: " + self.headers["Sec-WebSocket-Protocol"])
            upstream.sendall(("\r\n".join(lines) + "\r\n\r\n").encode())
            upstream.settimeout(None)
            client = self.connection
            client.settimeout(None)
            self.close_connection = True
            sys.stdout.write("%s %s event stream of %s… opened\n" % (time.strftime("%H:%M:%S"), self.client_address[0], session_id[:8]))
            sys.stdout.flush()

            def pump(source, sink):
                try:
                    while True:
                        chunk = source.recv(65536)
                        if not chunk:
                            break
                        sink.sendall(chunk)
                except OSError:
                    pass
                for end in (source, sink):
                    try:
                        end.shutdown(socket.SHUT_RDWR)
                    except OSError:
                        pass

            back = threading.Thread(target=pump, args=(upstream, client), daemon=True)
            back.start()
            pump(client, upstream)
            back.join(5)
            upstream.close()

        # --- /d/<simulator>/touch/<command>: Apple XCUITest finger and keyboard input
        def touch_route(self, device, rest, body):
            command = rest.strip("/")
            if device.get("kind") != "simulator":
                return self.reply(501, webdriver_error("unsupported operation",
                    "Native touch through this bridge works on the iOS Simulator. A physical iPhone needs the touch agent signed with "
                    "the owner's Apple developer account and installed from Xcode; that has not been set up or tested here."
                    if device.get("platform") == "ios" else "Android phones take native touches through the appium route."))
            if device["state"] != "online":
                return self.reply(503, webdriver_error("device disconnected", "The simulator is %s." % device["state"]))
            if bridge.touch is None or not bridge.touch.available():
                return self.reply(501, webdriver_error("unsupported operation", "Native touch needs a Mac with Xcode and the Host/TouchAgent folder next to the bridge."))
            if command == "stop" and self.command == "POST":
                return self.reply(200, {"stopped": bridge.touch.stop(device["id"])})
            if command == "open" and self.command == "POST":
                try:
                    url = str((json.loads(body or b"{}") or {}).get("url", ""))
                except ValueError:
                    url = ""
                if not re.match(r"^https?://[^\s]+$", url):
                    return self.reply(400, webdriver_error("invalid argument", "Give an http or https address."))
                code, out = bridge.inventory.run([bridge.inventory.tools["xcrun"], "simctl", "openurl", device["id"], url], 30)
                if code != 0:
                    return self.reply(500, webdriver_error("unknown error", "The simulator did not open the address: " + text_of(out)[-200:]))
                return self.reply(200, {"ok": True, "opened": url, "input": "Apple simctl openurl (the simulator's Safari opens the address itself)"})
            if TouchAgents.COMMANDS.get(command) != self.command:
                return self.reply(404, webdriver_error("unknown command", "Touch commands: open, stop, %s." % ", ".join(sorted(TouchAgents.COMMANDS))))
            entry = bridge.touch.ensure(device["id"])
            if entry["state"] == "failed":
                return self.reply(500, webdriver_error("unknown error", "The touch agent could not start: " + entry["problem"]))
            if entry["state"] != "ready":
                return self.reply(503, webdriver_error("touch agent starting", "The touch agent is starting (the first start builds it with Xcode and takes a few minutes). Ask again shortly."),
                                  extra={"Retry-After": "5"})
            status, content_type, data = forward("127.0.0.1", entry["port"], self.command, "/" + command, body, self.headers.get("Content-Type"),
                                                 timeout=230, extra_headers={"x-agent-token": entry["token"]})
            return self.reply(status, data, content_type)

    return Handler


# ---------------------------------------------------------------- start-up helpers

def find_tools(args=None):
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT") or ""
    exe = ".exe" if os.name == "nt" else ""

    def locate(given, name, *sdk_parts):
        if given:
            return given
        found = shutil.which(name)
        if found:
            return found
        candidate = os.path.join(sdk, *sdk_parts, name + exe) if sdk else ""
        return candidate if candidate and os.path.exists(candidate) else None

    tools = {
        "adb": locate(getattr(args, "adb", None), "adb", "platform-tools"),
        "emulator": locate(getattr(args, "emulator", None), "emulator", "emulator"),
        "xcrun": shutil.which("xcrun") if sys.platform == "darwin" else None,
        "safaridriver": "/usr/bin/safaridriver" if sys.platform == "darwin" and os.path.exists("/usr/bin/safaridriver") else None,
        "sdk": sdk,
    }
    return tools


def state_dir():
    path = os.path.join(os.path.expanduser("~"), ".devicelab-bridge")
    os.makedirs(path, exist_ok=True)
    try:
        os.chmod(path, 0o700)
    except OSError:
        pass
    return path


def load_key(folder):
    path = os.path.join(folder, "key")
    if os.path.exists(path):
        with open(path) as saved:
            key = saved.read().strip()
        if len(key) >= 24:
            return key
    key = secrets.token_urlsafe(24)
    handle = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(handle, "w") as out:
        out.write(key + "\n")
    return key


def local_address():
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        probe.connect(("192.0.2.1", 9))  # sends nothing; only asks the system which address it would use
        return probe.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        probe.close()


def certificate_fingerprint(cert_path):
    return hashlib.sha256(ssl.PEM_cert_to_DER_cert(open(cert_path).read())).hexdigest()


def ensure_certificate(folder, addresses):
    """Makes this bridge's own certificate (once) with the openssl program. Returns (cert, key, fingerprint)."""
    cert, key = os.path.join(folder, "cert.pem"), os.path.join(folder, "cert-key.pem")
    names_file = os.path.join(folder, "cert-addresses.txt")
    wanted = ",".join(sorted(set(addresses)))
    fresh = os.path.exists(cert) and os.path.exists(key) and os.path.exists(names_file) and open(names_file).read() == wanted \
        and time.time() - os.path.getmtime(cert) < 380 * 86400
    if not fresh:
        openssl = shutil.which("openssl")
        if not openssl:
            raise RuntimeError("--tls needs the openssl program, which was not found on this computer.")
        config = os.path.join(folder, "openssl.cnf")
        alt = ",".join(["IP:" + a for a in sorted(set(addresses))] + ["DNS:localhost"])
        with open(config, "w") as out:
            out.write("[req]\ndistinguished_name=dn\nx509_extensions=v3\nprompt=no\n[dn]\nCN=DeviceLab Bridge\n[v3]\nsubjectAltName=%s\n"
                      "basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\n" % alt)
        code, out = run([openssl, "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes", "-days", "397", "-keyout", key, "-out", cert, "-config", config], 60)
        if code != 0:
            raise RuntimeError("openssl could not make the certificate: " + text_of(out)[-300:])
        try:
            os.chmod(key, 0o600)
        except OSError:
            pass
        with open(names_file, "w") as out:
            out.write(wanted)
    return cert, key, certificate_fingerprint(cert)


def build(args, key):
    tools = find_tools(args)
    folder = state_dir()
    log_dir = args.log_dir or os.path.join(folder, "logs")
    os.makedirs(log_dir, exist_ok=True)
    chromedrivers = list(args.chromedriver or [])
    if not chromedrivers and shutil.which("chromedriver"):
        chromedrivers = [shutil.which("chromedriver")]
    inventory = Inventory(tools, reverse_ports=args.reverse or [])
    drivers = Drivers(tools, chromedrivers, args.appium, log_dir)
    emulators = Emulators(tools, args.max_emulators, args.headless_emulators, log_dir, reserve_mb=args.emulator_reserve_mb)
    bridge = Bridge(key, inventory, drivers, emulators, tls=args.tls, allow_any_address=args.allow_any_address)
    agent_project = getattr(args, "touch_agent", None) or os.path.join(os.path.dirname(os.path.abspath(__file__)), "TouchAgent")
    if getattr(args, "record_proxy", None) is not None:
        names = dict(pair.split("=", 1) for pair in (getattr(args, "proxy_name", None) or []) if "=" in pair)
        bridge.recorder = TrafficRecorder(names)
        bridge.recorder.start(args.record_proxy)
    bridge.touch = TouchAgents(tools, agent_project, os.path.join(folder, "touch-agent-build"), log_dir)
    return bridge, tools


def print_devices(devices, gone):
    if not devices:
        print("  No phone is connected. Plug one in with a USB cable and switch on USB debugging.")
    for d in devices:
        target = d.get("matches_devicelab_device")
        print("  %-22s %-9s %-9s %s %s, %s %s%s" % (d["id"], d["kind"], d["state"], d.get("manufacturer", ""), d.get("model", "") or d.get("name", ""),
                                              "Android" if d["platform"] == "android" else "iOS", d.get("os_version", ""),
                                              ("  -> DeviceLab device %d (%s)" % (target, TARGETS[target]["name"])) if target else ""))
        if d.get("advice"):
            print("      " + d["advice"])
    for d in gone:
        print("  %-22s no longer connected" % d["id"])


def serve(args):
    folder = state_dir()
    key = args.key or os.environ.get("DEVICELAB_BRIDGE_KEY") or load_key(folder)
    if len(key) < 16:
        sys.exit("The key must have at least 16 characters.")
    bridge, tools = build(args, key)
    address = args.bind or local_address()
    server = ThreadingHTTPServer((address if args.bind else "0.0.0.0", args.port), make_handler(bridge))
    server.daemon_threads = True
    fingerprint = ""
    if args.tls:
        cert, cert_key, fingerprint = ensure_certificate(folder, [address, "127.0.0.1"])
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.minimum_version = ssl.TLSVersion.TLSv1_2
        context.load_cert_chain(cert, cert_key)
        server.socket = context.wrap_socket(server.socket, server_side=True)
    devices = bridge.inventory.scan()

    def watch():
        while True:
            time.sleep(args.scan_seconds)
            try:
                bridge.inventory.scan()
            except Exception as error:  # noqa: BLE001 - keep watching
                sys.stderr.write("scan problem: %s\n" % error)
    threading.Thread(target=watch, daemon=True).start()

    print("DeviceLab Bridge %s" % VERSION)
    print("  Address for the app:  %s://%s:%d" % ("https" if args.tls else "http", address, args.port))
    if args.print_key:
        print("  Key for the app:      %s" % key)
    else:
        print("  Key for the app:      saved in %s (start with --print-key to show it)" % os.path.join(folder, "key"))
    if args.tls:
        print("  Certificate check:    %s" % fingerprint)
    else:
        print("  Not encrypted: anyone on this network could read what passes. Use --tls, and only run this on your own network.")
    print("  adb: %s | chromedriver versions: %s | Appium: %s | Safari: %s" % (
        tools["adb"] or "NOT FOUND", ", ".join(map(str, bridge.drivers.versions())) or "none given", args.appium or "not given",
        "yes" if tools["safaridriver"] else "only on a Mac"))
    if bridge.recorder:
        print("  Recording proxy:      127.0.0.1:%d (this Mac's web proxy is %s; switch with: sudo python3 %s system-proxy on --record-proxy %d)" % (
            bridge.recorder.port, bridge.recorder.system_proxy(), os.path.basename(__file__), bridge.recorder.port))
    print("Connected now:")
    print_devices(*bridge.inventory.listing())
    sys.stdout.flush()
    if args.ready_file:
        with open(args.ready_file, "w") as out:
            json.dump({"address": "%s://%s:%d" % ("https" if args.tls else "http", address, args.port), "fingerprint": fingerprint, "devices": len(devices)}, out)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        bridge.drivers.stop()
        if bridge.touch:
            bridge.touch.stop_all()
        if args.stop_emulators_on_exit:
            bridge.emulators.stop_all()


def setup_emulators(args):
    """Creates Android emulators (one per DeviceLab Android device) with Google's own tools."""
    tools = find_tools(args)
    sdk = tools["sdk"]
    manager = None
    for sub in ("cmdline-tools/latest/bin", "cmdline-tools/bin", "tools/bin"):
        candidate = os.path.join(sdk, sub, "avdmanager" + (".bat" if os.name == "nt" else ""))
        if sdk and os.path.exists(candidate):
            manager = os.path.dirname(candidate)
            break
    if not manager:
        sys.exit("Google's Android command-line tools were not found. Install Android Studio, then set ANDROID_HOME to its SDK folder.")
    ext = ".bat" if os.name == "nt" else ""
    code, out = run([os.path.join(manager, "sdkmanager" + ext), "--install", "emulator", "platform-tools", args.image], 1800, input_bytes=b"y\n" * 40)
    print(text_of(out)[-400:])
    if code != 0:
        sys.exit("The Android system image could not be installed.")
    made = []
    for number in range(2, 2 + args.count):
        name = "devicelab-%d" % number
        code, out = run([os.path.join(manager, "avdmanager" + ext), "create", "avd", "--force", "-n", name, "-k", args.image, "--device", args.device], 300, input_bytes=b"no\n")
        if code != 0:
            sys.exit("Emulator %s could not be created: %s" % (name, text_of(out)[-300:]))
        avd_home = os.environ.get("ANDROID_AVD_HOME") or os.path.join(os.path.expanduser("~"), ".android", "avd")
        config = os.path.join(avd_home, name + ".avd", "config.ini")
        if os.path.exists(config) and args.data_gb:
            lines = [line for line in open(config).read().splitlines() if not line.startswith("disk.dataPartition.size")]
            lines.append("disk.dataPartition.size=%dG" % args.data_gb)
            with open(config, "w") as out_file:
                out_file.write("\n".join(lines) + "\n")
        made.append(name)
        print("created emulator %s (for DeviceLab device %d, %s)" % (name, number, TARGETS.get(number, {}).get("name", "extra")))
    print("Done: " + ", ".join(made))


def main(argv=None):
    parser = argparse.ArgumentParser(description="DeviceLab Bridge: phones on this computer, for the DeviceLab app.")
    parser.add_argument("command", nargs="?", default="serve", choices=["serve", "list", "setup-emulators", "system-proxy"])
    parser.add_argument("state", nargs="?", choices=["on", "off"], help="system-proxy: on or off")
    parser.add_argument("--record-proxy", type=int, nargs="?", const=8899, help="record what Safari sends: a proxy on 127.0.0.1 at this port (default 8899)")
    parser.add_argument("--proxy-name", action="append", help="name=address: a name the recording proxy reaches at that address (a test website on this computer)")
    parser.add_argument("--port", type=int, default=7070)
    parser.add_argument("--bind", help="this computer's address to listen on (default: all, shown address is the Wi-Fi one)")
    parser.add_argument("--key", help="use this key instead of the saved one (at least 16 characters)")
    parser.add_argument("--print-key", action="store_true", help="show the key when starting")
    parser.add_argument("--tls", action="store_true", help="encrypt the connection (needs openssl)")
    parser.add_argument("--allow-any-address", action="store_true", help="also answer addresses outside your own network (not recommended)")
    parser.add_argument("--adb")
    parser.add_argument("--emulator")
    parser.add_argument("--chromedriver", action="append", help="path of a chromedriver; give it once per Chrome version")
    parser.add_argument("--appium", help="address of Appium on this computer, e.g. http://127.0.0.1:4723")
    parser.add_argument("--reverse", type=int, action="append", help="a port of this computer the phones should reach as localhost:<port> (repeatable)")
    parser.add_argument("--touch-agent", help="folder of the iOS touch agent (default: TouchAgent next to this file)")
    parser.add_argument("--max-emulators", type=int, default=5)
    parser.add_argument("--emulator-reserve-mb", type=int, default=1200, help="memory that must stay free when another emulator is started")
    parser.add_argument("--headless-emulators", action="store_true", help="start emulators without a window")
    parser.add_argument("--stop-emulators-on-exit", action="store_true")
    parser.add_argument("--scan-seconds", type=float, default=3.0)
    parser.add_argument("--log-dir")
    parser.add_argument("--ready-file", help=argparse.SUPPRESS)
    parser.add_argument("--count", type=int, default=4, help="setup-emulators: how many (default 4, for devices 2-5)")
    parser.add_argument("--image", default=EMULATOR_IMAGE)
    parser.add_argument("--device", default="pixel_6")
    parser.add_argument("--data-gb", type=int, default=0)
    args = parser.parse_args(argv)
    if args.command == "list":
        inventory = Inventory(find_tools(args))
        inventory.scan()
        print_devices(*inventory.listing())
        return
    if args.command == "setup-emulators":
        return setup_emulators(args)
    if args.command == "system-proxy":
        return system_proxy(args)
    serve(args)


if __name__ == "__main__":
    main()
