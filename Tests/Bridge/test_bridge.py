#!/usr/bin/env python3
"""Tests for Host/devicelab_bridge.py. Standard library only.

    python3 Tests/Bridge/test_bridge.py

The phones here are a pretend adb (a function that answers like adb does) and the browser driver is a
small pretend WebDriver server. That checks the bridge's own rules (key, one phone per address, what
happens when a phone is unplugged). It does NOT check any real phone: that needs the phone itself.
"""
import base64
import http.client
import json
import os
import shutil
import socket
import ssl
import sys
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "Host"))
import devicelab_bridge as B  # noqa: E402

KEY = "test-key-0123456789abcdef"
PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 32

SAMSUNG = {"ro.product.manufacturer": "samsung", "ro.product.model": "SM-S938B", "ro.product.device": "pa3q",
           "ro.build.version.release": "15", "ro.build.version.sdk": "35", "ro.hardware": "qcom", "sys.boot_completed": "1"}
PIXEL = {"ro.product.manufacturer": "Google", "ro.product.model": "Pixel 9 Pro", "ro.product.device": "caiman",
         "ro.build.version.release": "15", "ro.build.version.sdk": "35", "ro.hardware": "caiman", "sys.boot_completed": "1"}
EMU = {"ro.product.manufacturer": "Google", "ro.product.model": "sdk_gphone64_x86_64", "ro.product.device": "emu64xa",
       "ro.build.version.release": "14", "ro.build.version.sdk": "34", "ro.kernel.qemu": "1", "ro.hardware": "ranchu", "sys.boot_completed": "1"}


class FakeAdb:
    """Answers like adb. `phones` maps serial -> (state, properties, chrome version)."""

    def __init__(self):
        self.phones = {}
        self.calls = []
        self.screens = {}  # serial -> {"size": "WxH" or None, "density": str or None}: overrides set with wm

    def __call__(self, command, timeout=15, input_bytes=None):
        self.calls.append(command)
        args = command[1:]
        if args[:2] == ["devices", "-l"]:
            lines = ["List of devices attached"]
            for serial, (state, props, _) in self.phones.items():
                lines.append("%s\t%s usb:1-1 product:x model:%s device:x transport_id:1" % (serial, state, props.get("ro.product.model", "x").replace(" ", "_")))
            return 0, ("\n".join(lines) + "\n").encode()
        if args[:1] == ["-s"]:
            serial, rest = args[1], args[2:]
            phone = self.phones.get(serial)
            if not phone or phone[0] != "device":
                return 1, b"error: device not found"
            if rest == ["shell", "getprop"]:
                return 0, "".join("[%s]: [%s]\n" % item for item in phone[1].items()).encode()
            if rest[:3] == ["shell", "dumpsys", "package"]:
                return 0, ("    versionName=%s\n" % phone[2]).encode()
            if rest[:2] == ["shell", "wm"]:
                screen = self.screens.setdefault(serial, {"size": None, "density": None})
                what, value = rest[2], rest[3] if len(rest) > 3 else None
                if value == "reset":
                    screen[what] = None
                    return 0, b""
                if value is not None:
                    screen[what] = value
                    return 0, b""
                if what == "size":
                    return 0, ("Physical size: 1080x2400\n" + ("Override size: %s\n" % screen["size"] if screen["size"] else "")).encode()
                return 0, ("Physical density: 420\n" + ("Override density: %s\n" % screen["density"] if screen["density"] else "")).encode()
            if rest == ["exec-out", "screencap", "-p"]:
                return 0, PNG
            if rest[:1] == ["logcat"]:
                return 0, b"log line of " + serial.encode()
            if rest == ["wait-for-device"] or rest[:1] == ["reverse"]:
                return 0, b""
        if args[:1] == ["reconnect"]:
            return 0, b""
        return 1, b"unexpected"


class FakeDriver(BaseHTTPRequestHandler):
    """A pretend WebDriver server that remembers every request."""
    seen = []
    counter = [0]
    busy = [0]  # how many new-session requests answer "already in use" first

    def log_message(self, *args):
        pass

    def _answer(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"{}") if length else None
        FakeDriver.seen.append((self.command, self.path, body, self.headers.get("Authorization")))
        if self.command == "POST" and self.path == "/session" and FakeDriver.busy[0] > 0:
            FakeDriver.busy[0] -= 1
            data = json.dumps({"value": {"error": "unknown error", "message": "unknown error: Device emulator-5554 is already in use"}}).encode()
            self.send_response(500)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if self.command == "POST" and self.path == "/session":
            FakeDriver.counter[0] += 1
            value = {"sessionId": "sess%04d-aaaa-bbbb" % FakeDriver.counter[0], "capabilities": body["capabilities"]["alwaysMatch"]}
        elif self.path.endswith("/url") and self.command == "GET":
            value = "http://example.test/page"
        else:
            value = None
        data = json.dumps({"value": value}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    do_GET = do_POST = do_DELETE = _answer


class StubDrivers:
    """Points every route at the pretend driver."""

    def __init__(self, port):
        self.port, self.appium_url, self.tools = port, "http://127.0.0.1:%d" % port, {}

    def versions(self):
        return [113]

    def pick_chromedriver(self, chrome_version):
        major = chrome_version.split(".")[0] if chrome_version else ""
        return (113, "chromedriver"), ("" if major in ("", "113") else "Chrome on this phone is version %s and the bridge only has chromedriver 113." % major)

    def upstream(self, route, device):
        return "127.0.0.1", self.port, "", ""

    def stop(self):
        pass


class Rig:
    """One bridge, one pretend driver, one pretend adb."""

    def __init__(self, tls=False, folder=None):
        self.adb = FakeAdb()
        self.now = [1000.0]
        FakeDriver.seen = []
        self.driver = ThreadingHTTPServer(("127.0.0.1", 0), FakeDriver)
        threading.Thread(target=self.driver.serve_forever, daemon=True).start()
        self.inventory = B.Inventory({"adb": "adb"}, runner=self.adb, clock=lambda: self.now[0], reverse_ports=[8765])
        self.bridge = B.Bridge(KEY, self.inventory, StubDrivers(self.driver.server_address[1]), None, tls=tls, clock=lambda: self.now[0])
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), B.make_handler(self.bridge))
        self.fingerprint = ""
        self.tls = tls
        if tls:
            cert, key, self.fingerprint = B.ensure_certificate(folder, ["127.0.0.1"])
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.load_cert_chain(cert, key)
            self.server.socket = context.wrap_socket(self.server.socket, server_side=True)
            self.cert = cert
        self.port = self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def tick(self, seconds=5):
        self.now[0] += seconds

    def call(self, method, path, body=None, key=KEY, raw=False):
        if self.tls:
            context = ssl.create_default_context(cafile=self.cert)
            connection = http.client.HTTPSConnection("127.0.0.1", self.port, timeout=10, context=context)
        else:
            connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        headers = {}
        if key is not None:
            headers["Authorization"] = "Basic " + base64.b64encode(("devicelab:" + key).encode()).decode()
        data = json.dumps(body).encode() if body is not None else None
        if data:
            headers["Content-Type"] = "application/json"
        connection.request(method, path, body=data, headers=headers)
        answer = connection.getresponse()
        payload = answer.read()
        connection.close()
        if raw:
            return answer.status, payload, answer.getheader("Content-Type")
        return answer.status, json.loads(payload or b"null")

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.driver.shutdown()
        self.driver.server_close()


class ReadingPhones(unittest.TestCase):
    def test_adb_list_is_read_with_every_state(self):
        text = ("* daemon started successfully\nList of devices attached\n"
                "R5CX123ABC             device usb:1-4 product:pa3qxxx model:SM_S938B device:pa3q transport_id:3\n"
                "emulator-5554          device product:sdk_gphone64_x86_64 model:sdk_gphone64_x86_64 device:emu64xa transport_id:1\n"
                "ZY22ABCDEF             unauthorized usb:1-2 transport_id:4\n"
                "0A1B2C3D               offline transport_id:5\n"
                "FFFF0000               no permissions (missing udev rules? user is in the plugdev group); see [http://developer.android.com/tools/device.html] usb:1-3 transport_id:6\n"
                "192.168.1.20:5555      device product:caiman model:Pixel_9_Pro device:caiman transport_id:7\n")
        found = B.parse_adb_devices(text)
        self.assertEqual([d["serial"] for d in found], ["R5CX123ABC", "emulator-5554", "ZY22ABCDEF", "0A1B2C3D", "FFFF0000", "192.168.1.20:5555"])
        self.assertEqual([d["state"] for d in found], ["device", "device", "unauthorized", "offline", "no permissions", "device"])
        self.assertTrue(found[0]["usb"])
        self.assertFalse(found[1]["usb"])

    def test_a_phone_is_called_physical_only_when_it_says_so(self):
        self.assertEqual(B.android_kind("R5CX123ABC", SAMSUNG), "physical")
        self.assertEqual(B.android_kind("emulator-5554", EMU), "emulator")
        # An emulator reached over the network has an ordinary-looking serial; its own properties still give it away.
        self.assertEqual(B.android_kind("10.0.0.5:5555", EMU), "emulator")
        self.assertEqual(B.android_kind("10.0.0.5:5555", {"ro.product.model": "Android SDK built for x86", "ro.hardware": "goldfish"}), "emulator")

    def test_the_five_models_are_matched_by_the_phones_own_model_code(self):
        self.assertEqual(B.match_target("android", "samsung", "SM-S938B"), 2)
        self.assertEqual(B.match_target("android", "samsung", "SM-S938U1"), 2)
        self.assertEqual(B.match_target("android", "vivo", "V2413"), 3)
        self.assertEqual(B.match_target("android", "Google", "Pixel 9 Pro"), 4)
        self.assertIsNone(B.match_target("android", "Google", "Pixel 9 Pro XL"))
        self.assertIsNone(B.match_target("android", "Google", "Pixel 9"))
        self.assertEqual(B.match_target("android", "Xiaomi", "25010PN30G"), 5)
        self.assertIsNone(B.match_target("android", "samsung", "SM-S928B"))

    def test_an_emulator_is_never_matched_to_a_handset(self):
        fake_samsung = dict(SAMSUNG, **{"ro.kernel.qemu": "1"})
        device = B.describe_android({"serial": "emulator-5554", "state": "device", "usb": False, "transport_model": ""}, fake_samsung, "113.0.5672.136")
        self.assertEqual(device["kind"], "emulator")
        self.assertIsNone(device["matches_devicelab_device"])
        self.assertIn("not a handset", device["note"])

    def test_states_come_with_plain_advice(self):
        device = B.describe_android({"serial": "ZY22", "state": "unauthorized", "usb": True, "transport_model": ""}, {}, "")
        self.assertEqual(device["state"], "unauthorized")
        self.assertIn("Allow", device["advice"])
        self.assertEqual(device["routes"], [])
        self.assertEqual(device["kind"], "unknown")

    def test_apple_device_list_is_read(self):
        text = ("== Devices ==\nMacBook Pro (00006000-000000000000001E)\nYash's iPhone (16.7.10) (aabbccddeeff00112233445566778899aabbccdd)\n\n"
                "== Devices Offline ==\nOld iPad (15.8) (00008030-001C195E0E88802E)\n\n"
                "== Simulators ==\niPhone 16 Pro Simulator (18.2) (5A0B3E4C-1111-2222-3333-444455556666)\n")
        found = B.parse_xctrace(text)
        self.assertEqual([(d["name"], d["os_version"], d["state"]) for d in found],
                         [("Yash's iPhone", "16.7.10", "online"), ("Old iPad", "15.8", "offline")])
        described = B.describe_ios(found[0])
        self.assertEqual(described["kind"], "physical")
        self.assertIsNone(described["matches_devicelab_device"])
        self.assertIn("cannot confirm that it is an iPhone 8", described["note"])


class TyingASessionToOnePhone(unittest.TestCase):
    PHONE = {"id": "R5CX123ABC", "kind": "physical"}

    def test_chrome_always_opens_the_phone_of_the_address(self):
        asked = {"capabilities": {"alwaysMatch": {"browserName": "chrome", "goog:chromeOptions": {
            "androidDeviceSerial": "SOMEONE-ELSE", "androidPackage": "com.android.chrome", "debuggerAddress": "10.0.0.9:9222",
            "binary": "/bin/sh", "args": ["--user-agent=x"]}, "goog:loggingPrefs": {"performance": "ALL"}},
            "firstMatch": [{"goog:chromeOptions": {"androidDeviceSerial": "OTHER"}}]},
            "desiredCapabilities": {"chromeOptions": {"androidDeviceSerial": "OLD-STYLE"}}}
        bound = B.bind_capabilities(asked, "chrome", self.PHONE)
        options = bound["capabilities"]["alwaysMatch"]["goog:chromeOptions"]
        self.assertEqual(options["androidDeviceSerial"], "R5CX123ABC")
        self.assertNotIn("debuggerAddress", options)
        self.assertNotIn("binary", options)
        self.assertEqual(options["args"], ["--user-agent=x"])  # harmless settings are kept
        self.assertEqual(bound["capabilities"]["alwaysMatch"]["goog:loggingPrefs"], {"performance": "ALL"})
        self.assertNotIn("desiredCapabilities", bound)
        self.assertNotIn("OTHER", json.dumps(bound))
        self.assertNotIn("SOMEONE-ELSE", json.dumps(bound))

    def test_appium_always_opens_the_phone_of_the_address(self):
        asked = {"capabilities": {"alwaysMatch": {"platformName": "Android", "appium:udid": "OTHER", "appium:avd": "x",
                                                  "appium:remoteAdbHost": "10.0.0.9", "appium:appPackage": "com.android.settings"}}}
        always = B.bind_capabilities(asked, "appium", self.PHONE)["capabilities"]["alwaysMatch"]
        self.assertEqual(always["appium:udid"], "R5CX123ABC")
        self.assertNotIn("appium:avd", always)
        self.assertNotIn("appium:remoteAdbHost", always)
        self.assertEqual(always["appium:appPackage"], "com.android.settings")

    def test_safari_always_opens_the_iphone_of_the_address(self):
        always = B.bind_capabilities({"capabilities": {"alwaysMatch": {"safari:deviceUDID": "OTHER", "safari:useSimulator": True}}},
                                     "safari", {"id": "UDID-1", "kind": "physical"})["capabilities"]["alwaysMatch"]
        self.assertEqual(always["safari:deviceUDID"], "UDID-1")
        self.assertIs(always["safari:useSimulator"], False)
        self.assertEqual(always["platformName"], "iOS")

    def test_nonsense_input_does_not_break_it(self):
        bound = B.bind_capabilities(["not", "a", "dict"], "chrome", self.PHONE)
        self.assertEqual(bound["capabilities"]["alwaysMatch"]["goog:chromeOptions"]["androidDeviceSerial"], "R5CX123ABC")


class ChoosingTheDriver(unittest.TestCase):
    def test_the_driver_matching_the_phones_chrome_is_chosen(self):
        def runner(command, timeout=15, input_bytes=None):
            return 0, ("ChromeDriver %s.0.1.2 (abc)" % ("113" if "113" in command[0] else "131")).encode()
        drivers = B.Drivers({}, ["/opt/cd113", "/opt/cd131"], None, tempfile.gettempdir(), runner=runner)
        self.assertEqual(drivers.versions(), [113, 131])
        entry, warning = drivers.pick_chromedriver("131.0.6778.200")
        self.assertEqual(entry, (131, "/opt/cd131"))
        self.assertEqual(warning, "")
        entry, warning = drivers.pick_chromedriver("126.0.1.1")
        self.assertEqual(entry[0], 131)
        self.assertIn("version 126", warning)
        self.assertIn("chromedriver 126", warning)

    def test_no_driver_is_said_plainly(self):
        drivers = B.Drivers({}, [], None, tempfile.gettempdir())
        entry, warning = drivers.pick_chromedriver("131.0")
        self.assertIsNone(entry)
        self.assertIn("--chromedriver", warning)

    def test_second_request_waits_for_a_driver_that_is_still_starting(self):
        """Two phones asked for Chrome at the same moment: the second got the port before the driver listened."""
        runner = lambda command, seconds=10: (0, b"ChromeDriver 113.0.1 (x)")
        drivers = B.Drivers({}, ["/opt/cd113"], None, tempfile.gettempdir(), runner=runner)
        listener = socket.socket()
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]

        class Slow:
            def poll(self):
                return None

            def terminate(self):
                pass

        started = []

        def popen(command, **kw):
            started.append(command)
            threading.Timer(1.0, listener.listen).start()  # the driver needs a second before it listens
            return Slow()

        drivers.popen = popen
        results = []

        def ask():
            if results or started:  # later callers come in through the normal way, like real requests
                port_given = drivers.upstream("chrome", {"chrome_version": "113.0.1"})[1]
            else:
                port_given = drivers._start("chromedriver-113", ["/opt/cd113"], port)
            try:
                socket.create_connection(("127.0.0.1", port_given), timeout=1).close()
                results.append("answers")
            except OSError as error:
                results.append("refused: %s" % error)

        threads = [threading.Thread(target=ask) for _ in range(4)]
        for thread in threads:
            thread.start()
            time.sleep(0.1)
        for thread in threads:
            thread.join()
        listener.close()
        self.assertEqual(len(started), 1, "one driver for both")
        self.assertEqual(results, ["answers"] * 4)


class TheBridge(unittest.TestCase):
    def setUp(self):
        self.rig = Rig()
        self.rig.adb.phones = {"R5CX123ABC": ("device", SAMSUNG, "131.0.6778.200"), "emulator-5554": ("device", EMU, "113.0.5672.136"),
                               "PIX9PRO001": ("device", PIXEL, "113.0.5672.136")}
        self.rig.inventory.scan()

    def tearDown(self):
        self.rig.close()

    def new_session(self, serial, route="chrome", body=None):
        status, answer = self.rig.call("POST", "/d/%s/%s/session" % (serial, route), body or {"capabilities": {"alwaysMatch": {}}})
        self.assertEqual(status, 200, answer)
        return answer["value"]["sessionId"]

    def test_a_phone_still_held_by_a_dead_session_is_tried_again(self):
        self.rig.bridge.busy_wait = 0.05
        FakeDriver.busy[0] = 2
        sid = self.new_session("emulator-5554")
        self.assertTrue(sid.startswith("sess"))
        tries = [c for c in FakeDriver.seen if c[0] == "POST" and c[1] == "/session"]
        self.assertEqual(len(tries), 3)

    def test_a_phone_held_for_too_long_is_reported(self):
        self.rig.bridge.busy_wait = 0.05
        FakeDriver.busy[0] = 9
        status, answer = self.rig.call("POST", "/d/emulator-5554/chrome/session", {"capabilities": {"alwaysMatch": {}}})
        FakeDriver.busy[0] = 0
        self.assertEqual(status, 500)
        self.assertIn("already in use", answer["value"]["message"])

    # --- the screen of a virtual phone
    def test_a_virtual_phone_gets_a_profiles_screen_and_reports_it(self):
        status, answer = self.rig.call("GET", "/bridge/devices/emulator-5554/display")
        self.assertEqual(status, 200, answer)
        self.assertEqual((answer["size"], answer["density"], answer["changed"]), ([1080, 2400], 420, False))
        status, answer = self.rig.call("POST", "/bridge/devices/emulator-5554/display", {"width": 1440, "height": 3120, "density": 600})
        self.assertEqual(status, 200, answer)
        self.assertEqual((answer["size"], answer["density"], answer["changed"]), ([1440, 3120], 600, True))
        self.assertEqual((answer["pixel_ratio"], answer["css_screen"]), (3.75, [384, 832]))
        self.assertEqual(answer["physical_size"], [1080, 2400])
        self.assertIn("virtual phone", answer["note"])
        status, answer = self.rig.call("POST", "/bridge/devices/emulator-5554/display", {"reset": True})
        self.assertEqual((status, answer["size"], answer["density"], answer["changed"]), (200, [1080, 2400], 420, False))

    def test_a_physical_phones_screen_is_read_but_never_changed(self):
        status, answer = self.rig.call("GET", "/bridge/devices/R5CX123ABC/display")
        self.assertEqual(status, 200, answer)
        self.assertIn("own screen", answer["note"])
        status, answer = self.rig.call("POST", "/bridge/devices/R5CX123ABC/display", {"width": 1440, "height": 3120, "density": 600})
        self.assertEqual(status, 409)
        self.assertIn("physical phone", answer["value"]["message"])
        changes = [c for c in self.rig.adb.calls if c[:5] == ["adb", "-s", "R5CX123ABC", "shell", "wm"] and len(c) > 6]
        self.assertEqual(changes, [])

    def test_screen_numbers_are_checked(self):
        for body in ({"width": 1440, "height": 3120}, {"width": "1440", "height": 3120, "density": 600}, {"width": 1440.5, "height": 3120, "density": 600},
                     {"width": 99999, "height": 3120, "density": 600}, {"width": True, "height": 3120, "density": 600}, ["x"]):
            status, answer = self.rig.call("POST", "/bridge/devices/emulator-5554/display", body)
            self.assertEqual(status, 400, (body, answer))
        self.assertIsNone(self.rig.adb.screens.get("emulator-5554", {}).get("size"))

    def test_the_screen_needs_the_key(self):
        status, _ = self.rig.call("POST", "/bridge/devices/emulator-5554/display", {"reset": True}, key="wrong-key-0000000000000000")
        self.assertEqual(status, 401)

    # --- the key
    def test_status_says_only_that_a_bridge_is_here(self):
        status, answer = self.rig.call("GET", "/status", key=None)
        self.assertEqual(status, 200)
        self.assertNotIn("R5CX", json.dumps(answer))

    def test_everything_else_needs_the_key(self):
        for method, path in (("GET", "/bridge/devices"), ("GET", "/bridge/info"), ("GET", "/bridge/devices/R5CX123ABC/screenshot"),
                             ("POST", "/d/R5CX123ABC/chrome/session"), ("GET", "/d/R5CX123ABC/chrome/status")):
            for key in (None, "wrong-key-0000000000000000", ""):
                status, answer = self.rig.call(method, path, {} if method == "POST" else None, key=key)
                self.assertEqual(status, 401, (method, path, key))
            self.rig.bridge.failures.clear()
        self.assertEqual(FakeDriver.seen, [], "nothing reached the driver without the key")

    def test_wrong_keys_lock_the_address_out_for_a_minute(self):
        for _ in range(8):
            self.assertEqual(self.rig.call("GET", "/bridge/devices", key="wrong-key-0000000000000000")[0], 401)
        self.assertEqual(self.rig.call("GET", "/bridge/devices")[0], 429, "even the right key waits during the lockout")
        self.rig.tick(61)
        self.assertEqual(self.rig.call("GET", "/bridge/devices")[0], 200)

    def test_the_key_never_reaches_the_driver_program(self):
        self.new_session("R5CX123ABC")
        self.assertTrue(FakeDriver.seen)
        self.assertTrue(all(auth is None for _, _, _, auth in FakeDriver.seen))

    def test_only_addresses_of_your_own_network_are_answered(self):
        bridge = self.rig.bridge
        for good in ("127.0.0.1", "192.168.1.7", "10.0.0.4", "172.16.3.3", "::1", "fe80::1%en0", "::ffff:192.168.1.7"):
            self.assertTrue(bridge.address_allowed(good), good)
        for bad in ("8.8.8.8", "93.184.216.34", "2001:4860:4860::8888", "not-an-address"):
            self.assertFalse(bridge.address_allowed(bad), bad)

    # --- what is connected
    def test_devices_are_listed_as_what_they_are(self):
        status, answer = self.rig.call("GET", "/bridge/devices")
        self.assertEqual(status, 200)
        by_id = {d["id"]: d for d in answer["devices"]}
        self.assertEqual(by_id["R5CX123ABC"]["kind"], "physical")
        self.assertEqual(by_id["R5CX123ABC"]["matches_devicelab_device"], 2)
        self.assertEqual(by_id["R5CX123ABC"]["chrome_version"], "131.0.6778.200")
        self.assertIn("driver_note", by_id["R5CX123ABC"], "a Chrome/driver version mismatch is said, not hidden")
        self.assertEqual(by_id["PIX9PRO001"]["matches_devicelab_device"], 4)
        self.assertEqual(by_id["emulator-5554"]["kind"], "emulator")
        self.assertIsNone(by_id["emulator-5554"]["matches_devicelab_device"])
        status, info = self.rig.call("GET", "/bridge/info")
        self.assertEqual(info["online"], {"android_physical": 2, "android_emulators": 1, "ios_physical": 0, "ios_simulators": 0})

    def test_screenshot_comes_from_the_named_phone(self):
        status, data, kind = self.rig.call("GET", "/bridge/devices/PIX9PRO001/screenshot", raw=True)
        self.assertEqual((status, kind), (200, "image/png"))
        self.assertTrue(data.startswith(b"\x89PNG"))
        self.assertIn(["adb", "-s", "PIX9PRO001", "exec-out", "screencap", "-p"], self.rig.adb.calls)

    def test_unknown_phone_and_bad_names_are_refused(self):
        self.assertEqual(self.rig.call("GET", "/bridge/devices/NOPE")[0], 404)
        self.assertEqual(self.rig.call("POST", "/d/NOPE/chrome/session", {})[0], 404)
        self.assertEqual(self.rig.call("POST", "/d/R5CX123ABC;rm/chrome/session", {})[0], 404)
        self.assertEqual(self.rig.call("POST", "/d/R5CX123ABC/telnet/session", {})[0], 404)
        self.assertEqual(self.rig.call("GET", "/d/R5CX123ABC/chrome/shutdown")[0], 404, "only session commands pass through")

    # --- sessions
    def test_a_session_opens_the_phone_of_its_address_whatever_was_asked(self):
        self.new_session("PIX9PRO001", body={"capabilities": {"alwaysMatch": {"goog:chromeOptions": {"androidDeviceSerial": "R5CX123ABC"}}}})
        method, path, body, _ = FakeDriver.seen[-1]
        self.assertEqual((method, path), ("POST", "/session"))
        self.assertEqual(body["capabilities"]["alwaysMatch"]["goog:chromeOptions"]["androidDeviceSerial"], "PIX9PRO001")

    def test_one_phones_session_cannot_be_used_through_another_phone(self):
        samsung = self.new_session("R5CX123ABC")
        pixel = self.new_session("PIX9PRO001")
        self.assertNotEqual(samsung, pixel)
        self.assertEqual(self.rig.call("GET", "/d/R5CX123ABC/chrome/session/%s/url" % samsung)[0], 200)
        before = len(FakeDriver.seen)
        for path in ("/d/PIX9PRO001/chrome/session/%s/url" % samsung, "/d/R5CX123ABC/chrome/session/%s/url" % pixel,
                     "/d/R5CX123ABC/appium/session/%s/url" % samsung, "/d/R5CX123ABC/chrome/session/made-up-id/url"):
            status, answer = self.rig.call("GET", path)
            self.assertEqual(status, 404, path)
            self.assertEqual(answer["value"]["error"], "invalid session id")
        self.assertEqual(len(FakeDriver.seen), before, "refused requests never reach the driver")

    def test_closing_a_session_ends_it(self):
        session = self.new_session("R5CX123ABC")
        self.assertEqual(self.rig.call("DELETE", "/d/R5CX123ABC/chrome/session/" + session)[0], 200)
        self.assertEqual(self.rig.call("GET", "/d/R5CX123ABC/chrome/session/%s/url" % session)[0], 404)

    def test_a_new_session_replaces_a_stale_one_on_the_same_phone(self):
        first = self.new_session("R5CX123ABC")
        second = self.new_session("R5CX123ABC")
        self.assertIn(("DELETE", "/session/" + first), [(m, p) for m, p, _, _ in FakeDriver.seen])
        self.assertEqual(self.rig.bridge.sessions_of("R5CX123ABC"), [second])

    def test_browser_and_app_sessions_of_one_phone_live_side_by_side(self):
        chrome = self.new_session("R5CX123ABC", "chrome")
        appium = self.new_session("R5CX123ABC", "appium")
        self.assertEqual(sorted(self.rig.bridge.sessions_of("R5CX123ABC")), sorted([chrome, appium]))
        self.assertEqual(FakeDriver.seen[-1][2]["capabilities"]["alwaysMatch"]["appium:udid"], "R5CX123ABC")

    # --- unplugging and plugging back in
    def test_unplugged_phone_is_noticed_and_comes_back(self):
        session = self.new_session("R5CX123ABC")
        other = self.new_session("PIX9PRO001")
        phone = self.rig.adb.phones.pop("R5CX123ABC")
        self.rig.tick()
        self.rig.inventory.scan()
        status, answer = self.rig.call("GET", "/d/R5CX123ABC/chrome/session/%s/url" % session)
        self.assertEqual(status, 404)
        self.assertEqual(answer["value"]["error"], "device disconnected")
        status, answer = self.rig.call("GET", "/bridge/devices")
        self.assertEqual([d["id"] for d in answer["no_longer_connected"]], ["R5CX123ABC"])
        self.assertEqual(self.rig.call("GET", "/d/PIX9PRO001/chrome/session/%s/url" % other)[0], 200, "the other phone carries on")

        # It comes back first as "offline", then properly.
        self.rig.adb.phones["R5CX123ABC"] = ("offline", {}, "")
        self.rig.tick()
        self.rig.inventory.scan()
        status, answer = self.rig.call("POST", "/d/R5CX123ABC/chrome/session", {})
        self.assertEqual(status, 503)
        self.assertIn("Unplug it and plug it in again", answer["value"]["message"])
        self.assertEqual(self.rig.bridge.sessions_of("R5CX123ABC"), [], "the lost session is forgotten")

        self.rig.adb.phones["R5CX123ABC"] = phone
        self.rig.tick()
        self.rig.inventory.scan()
        fresh = self.new_session("R5CX123ABC")
        self.assertNotEqual(fresh, session)
        status, answer = self.rig.call("GET", "/bridge/devices")
        samsung = [d for d in answer["devices"] if d["id"] == "R5CX123ABC"][0]
        self.assertEqual(samsung["state"], "online")
        self.assertEqual(samsung["disconnects"], 1)
        self.assertEqual(answer["no_longer_connected"], [])
        status, events = self.rig.call("GET", "/bridge/events")
        told = [e["event"] for e in events["events"] if e["device"] == "R5CX123ABC"]
        self.assertIn("disconnected", told)
        self.assertIn("offline -> online", told)

    def test_a_phone_that_is_still_starting_is_not_offered_yet(self):
        booting = dict(EMU)
        booting.pop("sys.boot_completed")
        self.rig.adb.phones["emulator-5556"] = ("device", booting, "113.0.5672.136")
        self.rig.inventory.scan()
        status, answer = self.rig.call("GET", "/bridge/devices/emulator-5556")
        self.assertEqual((answer["state"], answer["routes"]), ("starting", []))
        self.assertEqual(self.rig.call("POST", "/d/emulator-5556/chrome/session", {})[0], 503)
        self.rig.adb.phones["emulator-5556"] = ("device", EMU, "113.0.5672.136")
        self.rig.tick()
        self.rig.inventory.scan()
        self.assertEqual(self.rig.call("GET", "/bridge/devices/emulator-5556")[1]["state"], "online")
        self.new_session("emulator-5556")

    def test_this_computers_website_port_is_passed_to_each_phone_when_it_comes_online(self):
        reversed_for = [c[2] for c in self.rig.adb.calls if c[3:] == ["reverse", "tcp:8765", "tcp:8765"]]
        self.assertEqual(sorted(reversed_for), ["PIX9PRO001", "R5CX123ABC", "emulator-5554"])
        self.rig.tick()
        self.rig.inventory.scan()
        self.assertEqual(len([c for c in self.rig.adb.calls if c[3:4] == ["reverse"]]), 3, "not repeated while the phone stays connected")

    def test_an_unauthorized_phone_gets_advice_not_a_session(self):
        self.rig.adb.phones["NEWPHONE01"] = ("unauthorized", {}, "")
        self.rig.inventory.scan()
        status, answer = self.rig.call("POST", "/d/NEWPHONE01/chrome/session", {})
        self.assertEqual(status, 503)
        self.assertIn("Allow USB debugging", answer["value"]["message"])
        self.assertEqual(self.rig.call("GET", "/bridge/devices/NEWPHONE01/screenshot")[0], 503)


@unittest.skipUnless(shutil.which("openssl"), "the openssl program is not on this computer")
class Encrypted(unittest.TestCase):
    def test_encrypted_bridge_and_its_certificate_check(self):
        folder = tempfile.mkdtemp()
        rig = Rig(tls=True, folder=folder)
        try:
            self.assertEqual(len(rig.fingerprint), 64)
            self.assertEqual(rig.call("GET", "/bridge/devices")[0], 200)
            # What the app pins is the SHA-256 of the certificate the server really presents.
            presented = ssl.get_server_certificate(("127.0.0.1", rig.port))
            import hashlib
            self.assertEqual(hashlib.sha256(ssl.PEM_cert_to_DER_cert(presented)).hexdigest(), rig.fingerprint)
            # A client that trusts only the usual authorities refuses this certificate (so pinning is needed, and is checked).
            with self.assertRaises(ssl.SSLError):
                connection = http.client.HTTPSConnection("127.0.0.1", rig.port, timeout=5, context=ssl.create_default_context())
                connection.request("GET", "/status")
            self.assertEqual(oct(os.stat(os.path.join(folder, "cert-key.pem")).st_mode & 0o777), "0o600")
            # The same certificate is kept on the next start, so the app's saved check stays valid.
            self.assertEqual(B.ensure_certificate(folder, ["127.0.0.1"])[2], rig.fingerprint)
        finally:
            rig.close()
            shutil.rmtree(folder, ignore_errors=True)


class TheSavedKey(unittest.TestCase):
    def test_key_is_made_once_and_kept_private(self):
        folder = tempfile.mkdtemp()
        try:
            first = B.load_key(folder)
            self.assertGreaterEqual(len(first), 24)
            self.assertEqual(B.load_key(folder), first)
            if os.name != "nt":
                self.assertEqual(oct(os.stat(os.path.join(folder, "key")).st_mode & 0o777), "0o600")
        finally:
            shutil.rmtree(folder, ignore_errors=True)

    def test_the_bridge_keeps_only_a_digest_of_the_key(self):
        bridge = B.Bridge(KEY, B.Inventory({}), StubDrivers(1), None)
        self.assertNotIn(KEY, repr(vars(bridge)))



class FakeAgent(BaseHTTPRequestHandler):
    """A pretend touch agent: answers only when its own password comes with the request."""
    seen = []
    token = ""

    def log_message(self, *args):
        pass

    def _answer(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"{}") if length else None
        ok = self.headers.get("x-agent-token") == FakeAgent.token
        FakeAgent.seen.append((self.command, self.path, body, ok, self.headers.get("Authorization")))
        data = json.dumps({"ok": True, "path": self.path} if ok else {"error": "wrong token"}).encode()
        self.send_response(200 if ok else 401)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    do_GET = do_POST = _answer


class FakeProcess:
    def __init__(self):
        self.ended = None

    def poll(self):
        return self.ended

    def wait(self, timeout=None):
        self.ended = 0

    def terminate(self):
        self.ended = -15


class TouchRoute(unittest.TestCase):
    SIM = "AAAAAAAA-1111-2222-3333-444444444444"

    def setUp(self):
        self.rig = Rig()
        self.folder = tempfile.mkdtemp()
        self.spawned = []
        self.servers = []
        FakeAgent.seen = []
        self.fail_spawn = False

        def spawn(udid, port, token):
            if self.fail_spawn:
                raise RuntimeError("Xcode could not build the touch agent")
            FakeAgent.token = token
            server = ThreadingHTTPServer(("127.0.0.1", port), FakeAgent)
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self.servers.append(server)
            process = FakeProcess()
            self.spawned.append((udid, port, token, process))
            return process

        self.opened = []

        def runner(command, timeout=None, **_):
            if command[1:3] == ["simctl", "openurl"]:
                self.opened.append(command[3:])
                return 0, b""
            return self.rig.adb(command, timeout)

        self.rig.inventory.run = runner
        self.rig.inventory.tools["xcrun"] = "xcrun"
        self.rig.bridge.touch = B.TouchAgents({"xcrun": "xcrun"}, self.folder, self.folder, self.folder, spawn=spawn)
        self.rig.inventory.scan()
        sim = B.describe_ios({"id": self.SIM, "kind": "simulator", "state": "online", "name": "iPhone 17 Pro", "model": "iPhone 17 Pro", "os_version": "26.2"})
        self.rig.inventory.devices[self.SIM] = sim
        self.rig.inventory.last_scan = self.rig.now[0]

    def tearDown(self):
        for server in self.servers:
            server.shutdown()
            server.server_close()
        self.rig.close()

    def wait_ready(self):
        for _ in range(60):
            status, answer = self.rig.call("GET", "/d/%s/touch/status" % self.SIM)
            if status != 503:
                return status, answer
            time.sleep(0.2)
        return status, answer

    def test_simulator_offers_touch_and_first_call_says_starting(self):
        self.assertEqual(B.describe_ios({"id": "x", "kind": "simulator", "state": "online"})["routes"], ["safari", "touch"])
        self.assertEqual(B.describe_ios({"id": "x", "kind": "physical", "state": "online"})["routes"], ["safari"])
        status, answer = self.rig.call("GET", "/d/%s/touch/status" % self.SIM)
        self.assertIn(status, (200, 503))
        status, answer = self.wait_ready()
        self.assertEqual(status, 200)
        self.assertEqual(len(self.spawned), 1, "one agent per simulator")

    def test_commands_reach_the_agent_with_its_own_password_not_the_bridge_key(self):
        self.wait_ready()
        status, answer = self.rig.call("POST", "/d/%s/touch/tap" % self.SIM, {"label": "Tap me"})
        self.assertEqual((status, answer["path"]), (200, "/tap"))
        command, path, body, token_ok, authorization = FakeAgent.seen[-1]
        self.assertEqual((command, path, body, token_ok), ("POST", "/tap", {"label": "Tap me"}, True))
        self.assertIsNone(authorization, "the bridge key must not be passed on to the agent")
        self.assertEqual(len(self.spawned), 1)

    def test_touch_needs_the_bridge_key(self):
        status, _ = self.rig.call("POST", "/d/%s/touch/tap" % self.SIM, {"x": 1, "y": 2}, key="wrong-key-wrong-key-wrong")
        self.assertEqual(status, 401)
        self.assertEqual(self.spawned, [])

    def test_unknown_touch_commands_and_wrong_methods_are_refused(self):
        self.wait_ready()
        for method, command in (("POST", "shell"), ("GET", "tap"), ("POST", "status"), ("POST", "../../bridge/info")):
            status, _ = self.rig.call(method, "/d/%s/touch/%s" % (self.SIM, command), {} if method == "POST" else None)
            self.assertEqual(status, 404, command)

    def test_open_uses_simctl_and_only_web_addresses(self):
        status, answer = self.rig.call("POST", "/d/%s/touch/open" % self.SIM, {"url": "http://localhost:8765/touch-test?d=1"})
        self.assertEqual(status, 200)
        self.assertEqual(self.opened, [[self.SIM, "http://localhost:8765/touch-test?d=1"]])
        for bad in ("file:///etc/passwd", "javascript:alert(1)", "", "http://a b"):
            status, _ = self.rig.call("POST", "/d/%s/touch/open" % self.SIM, {"url": bad})
            self.assertEqual(status, 400, bad)
        self.assertEqual(len(self.opened), 1)

    def test_android_and_physical_iphone_are_told_the_truth(self):
        self.rig.adb.phones["R5CX1234567"] = ("device", SAMSUNG, "131.0.6778.200")
        self.rig.inventory.scan()
        status, answer = self.rig.call("POST", "/d/R5CX1234567/touch/tap", {"x": 1, "y": 1})
        self.assertEqual(status, 501)
        phone = B.describe_ios({"id": "00008030-000A1234ABCD", "kind": "physical", "state": "online", "name": "My iPhone", "os_version": "16.7"})
        self.rig.inventory.devices[phone["id"]] = phone
        status, answer = self.rig.call("POST", "/d/%s/touch/tap" % phone["id"], {"x": 1, "y": 1})
        self.assertEqual(status, 501)
        self.assertIn("not been set up or tested", answer["value"]["message"])
        self.assertEqual(self.spawned, [])

    def test_a_failed_start_is_reported_not_hidden(self):
        self.fail_spawn = True
        status, answer = self.wait_ready()
        self.assertEqual(status, 500)
        self.assertIn("could not build", answer["value"]["message"])

    def test_agent_that_ended_is_started_again(self):
        self.wait_ready()
        self.spawned[0][3].ended = 0
        self.servers[0].shutdown()
        self.servers[0].server_close()
        self.servers.clear()
        status, _ = self.wait_ready()
        self.assertEqual(status, 200)
        self.assertEqual(len(self.spawned), 2)

    def test_stop_ends_the_agent(self):
        self.wait_ready()
        status, answer = self.rig.call("POST", "/d/%s/touch/stop" % self.SIM, {})
        self.assertEqual((status, answer["stopped"]), (200, True))
        self.assertEqual(FakeAgent.seen[-1][1], "/stop")


class EventStreamPassedOn(unittest.TestCase):
    """The driver's live event stream (a WebSocket on the computer) reaches the app only through the bridge."""

    def setUp(self):
        self.rig = Rig()
        self.rig.adb.phones["R5CX1234567"] = ("device", SAMSUNG, "113.0.5672.77")
        self.rig.adb.phones["PIXEL0001"] = ("device", PIXEL, "113.0.5672.77")
        self.rig.inventory.scan()
        # A pretend event stream: answers the WebSocket greeting, then sends back whatever it gets, reversed.
        self.upstream = socket.socket()
        self.upstream.bind(("127.0.0.1", 0))
        self.upstream.listen(2)
        self.greetings = []

        def serve():
            while True:
                try:
                    peer, _ = self.upstream.accept()
                except OSError:
                    return
                head = b""
                while b"\r\n\r\n" not in head:
                    head += peer.recv(4096)
                self.greetings.append(head.decode())
                peer.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
                while True:
                    chunk = peer.recv(4096)
                    if not chunk:
                        break
                    peer.sendall(chunk[::-1])
                peer.close()

        threading.Thread(target=serve, daemon=True).start()
        self.stream_port = self.upstream.getsockname()[1]
        original = FakeDriver._answer

        def with_stream(handler):
            length = int(handler.headers.get("Content-Length") or 0)
            body = json.loads(handler.rfile.read(length) or b"{}") if length else None
            FakeDriver.seen.append((handler.command, handler.path, body, handler.headers.get("Authorization")))
            data = json.dumps({"value": {"sessionId": "stream-session-0001", "capabilities": {"browserName": "chrome",
                               "webSocketUrl": "ws://127.0.0.1:%d/session/stream-session-0001" % self.stream_port}}}).encode()
            handler.send_response(200)
            handler.send_header("Content-Type", "application/json")
            handler.send_header("Content-Length", str(len(data)))
            handler.end_headers()
            handler.wfile.write(data)

        self.original = original
        FakeDriver.do_POST = with_stream

    def tearDown(self):
        FakeDriver.do_POST = self.original
        self.upstream.close()
        self.rig.close()

    def upgrade(self, path, key=KEY):
        peer = socket.create_connection(("127.0.0.1", self.rig.port), timeout=5)
        auth = "Authorization: Basic %s\r\n" % base64.b64encode(("devicelab:" + key).encode()).decode() if key else ""
        peer.sendall(("GET %s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                      "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n%s\r\n" % (path, self.rig.port, auth)).encode())
        head = b""
        while b"\r\n\r\n" not in head:
            chunk = peer.recv(4096)
            if not chunk:
                break
            head += chunk
        return peer, head.decode()

    def test_the_stream_address_is_replaced_by_the_bridges_own(self):
        status, answer = self.rig.call("POST", "/d/R5CX1234567/chrome/session", {"capabilities": {"alwaysMatch": {}}})
        address = answer["value"]["capabilities"]["webSocketUrl"]
        self.assertEqual(address, "ws://127.0.0.1:%d/d/R5CX1234567/chrome/events/stream-session-0001" % self.rig.port)
        self.assertNotIn(str(self.stream_port), address, "the driver's own port must not be shown")

    def test_bytes_pass_both_ways_and_the_key_stays_at_the_bridge(self):
        self.rig.call("POST", "/d/R5CX1234567/chrome/session", {"capabilities": {"alwaysMatch": {}}})
        peer, head = self.upgrade("/d/R5CX1234567/chrome/events/stream-session-0001")
        self.assertTrue(head.startswith("HTTP/1.1 101"), head)
        peer.sendall(b"abc123")
        got = b""
        while len(got) < 6:
            got += peer.recv(64)
        self.assertEqual(got, b"321cba")
        peer.close()
        self.assertIn("GET /session/stream-session-0001 HTTP/1.1", self.greetings[0])
        self.assertNotIn("Authorization", self.greetings[0], "the bridge key must not travel to the driver")

    def test_stream_needs_the_key_the_right_phone_and_a_known_session(self):
        self.rig.call("POST", "/d/R5CX1234567/chrome/session", {"capabilities": {"alwaysMatch": {}}})
        for path, key, code in (("/d/R5CX1234567/chrome/events/stream-session-0001", "wrong-key-wrong-key-wrong", "401"),
                                ("/d/R5CX1234567/chrome/events/stream-session-0001", None, "401"),
                                ("/d/PIXEL0001/chrome/events/stream-session-0001", KEY, "404"),
                                ("/d/R5CX1234567/appium/events/stream-session-0001", KEY, "404"),
                                ("/d/R5CX1234567/chrome/events/someone-elses-session", KEY, "404")):
            peer, head = self.upgrade(path, key)
            self.assertEqual(head.split(" ")[1], code, path)
            peer.close()
        self.assertEqual(self.greetings, [], "nothing may reach the driver's stream")

    def test_a_plain_request_to_the_stream_address_is_refused(self):
        self.rig.call("POST", "/d/R5CX1234567/chrome/session", {"capabilities": {"alwaysMatch": {}}})
        status, answer = self.rig.call("GET", "/d/R5CX1234567/chrome/events/stream-session-0001")
        self.assertEqual(status, 400)


class EmulatorCapacity(unittest.TestCase):
    """The bridge starts no more emulators than the limit and the computer's memory allow."""

    def make(self, free_mb, limit=5):
        self.free = [free_mb]
        self.started = []

        def runner(command, timeout=None, **_):
            if command[1:] == ["-list-avds"]:
                return 0, b"devicelab-2\ndevicelab-3\ndevicelab-4\n"
            return 0, b""

        emulators = B.Emulators({"emulator": "emulator", "adb": "adb"}, limit, True, tempfile.mkdtemp(), runner=runner, reserve_mb=1200,
                                memory=lambda: (7000, self.free[0]))
        real_popen = B.subprocess.Popen

        def fake_popen(command, **kwargs):
            self.started.append(command)
            self.free[0] -= 2300
            return FakeProcess()

        B.subprocess.Popen = fake_popen
        self.addCleanup(lambda: setattr(B.subprocess, "Popen", real_popen))
        emulators._port_busy = lambda port: False
        return emulators

    def test_starts_until_memory_would_run_out_then_says_so(self):
        emulators = self.make(free_mb=6400)
        self.assertEqual(emulators.start("devicelab-2", 1536, 1), "emulator-5554")
        self.assertEqual(emulators.start("devicelab-3", 1536, 1), "emulator-5556")
        with self.assertRaises(RuntimeError) as refused:
            emulators.start("devicelab-4", 1536, 1)
        self.assertIn("Not enough free memory", str(refused.exception))
        self.assertEqual(len(self.started), 2)
        self.assertIn("-cores", self.started[0])
        self.assertEqual(emulators.status()["machine"]["memory_mb"], 7000)

    def test_the_limit_still_applies_with_plenty_of_memory(self):
        emulators = self.make(free_mb=64000, limit=1)
        emulators.start("devicelab-2", 1536)
        with self.assertRaises(RuntimeError) as refused:
            emulators.start("devicelab-3", 1536)
        self.assertIn("limit of 1", str(refused.exception))

    def test_unknown_emulator_names_are_refused(self):
        with self.assertRaises(RuntimeError):
            self.make(free_mb=64000).start("somebody-elses-avd", 1536)


class FakeSite(BaseHTTPRequestHandler):
    """A tiny website: /ok, /redirect (302 to /ok), anything else 404."""
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path.startswith("/redirect"):
            self.send_response(302)
            self.send_header("Location", "/ok?after=redirect")
            self.send_header("Content-Length", "0")
            return self.end_headers()
        body = b"hello" if self.path.startswith("/ok") else b"nothing here"
        self.send_response(200 if self.path.startswith("/ok") else 404)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        sent = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        self.send_response(201)
        self.send_header("Content-Length", str(len(sent)))
        self.end_headers()
        self.wfile.write(sent)


class RecordingWhatSafariSends(unittest.TestCase):
    """The recording proxy: a real local website, real sockets. No Safari here; that is checked on a Mac."""

    def setUp(self):
        self.site = ThreadingHTTPServer(("127.0.0.1", 0), FakeSite)
        threading.Thread(target=self.site.serve_forever, daemon=True).start()
        self.site_port = self.site.server_address[1]
        self.recorder = B.TrafficRecorder({"my-site.test": "127.0.0.1"})
        self.proxy_port = self.recorder.start(0)
        self.addCleanup(self.recorder.stop)
        self.addCleanup(self.site.server_close)
        self.addCleanup(self.site.shutdown)

    def through_proxy(self, method, path, body=None):
        connection = http.client.HTTPConnection("127.0.0.1", self.proxy_port, timeout=10)
        connection.request(method, "http://my-site.test:%d%s" % (self.site_port, path), body=body)
        answer = connection.getresponse()
        data = answer.read()
        connection.close()
        return answer.status, data

    def test_status_codes_redirects_and_methods_are_written_down(self):
        self.assertEqual(self.through_proxy("GET", "/ok?x=1"), (200, b"hello"))
        self.assertEqual(self.through_proxy("GET", "/redirect")[0], 302)
        self.assertEqual(self.through_proxy("GET", "/missing.png")[0], 404)
        self.assertEqual(self.through_proxy("POST", "/collect", b"abc"), (201, b"abc"))
        # the recorder writes an entry just after it hands the answer on, so the last one can be a moment behind the reply
        deadline = time.time() + 3
        entries, newest = self.recorder.since(0)
        while len(entries) < 4 and time.time() < deadline:
            time.sleep(0.05)
            entries, newest = self.recorder.since(0)
        self.assertEqual([(e["method"], e["status"]) for e in entries], [("GET", 200), ("GET", 302), ("GET", 404), ("POST", 201)])
        self.assertEqual(entries[1]["location"], "/ok?after=redirect")
        self.assertTrue(entries[0]["url"].endswith("/ok?x=1"))
        self.assertEqual(entries[0]["bytes"], 5)
        self.assertGreaterEqual(entries[0]["ended"], entries[0]["started"])
        self.assertEqual(newest, 4)
        self.assertEqual([e["seq"] for e in self.recorder.since(2)[0]], [3, 4])

    def test_a_request_nobody_answers_is_written_down_as_failed(self):
        dead = socket.socket()
        dead.bind(("127.0.0.1", 0))
        port = dead.getsockname()[1]
        dead.close()
        connection = http.client.HTTPConnection("127.0.0.1", self.proxy_port, timeout=10)
        connection.request("GET", "http://127.0.0.1:%d/refused" % port)
        self.assertEqual(connection.getresponse().status, 502)
        connection.close()
        entry = self.recorder.since(0)[0][-1]
        self.assertEqual(entry["failure"], "connection refused")
        self.assertNotIn("status", entry)

    def test_plain_http_inside_a_tunnel_is_read_as_the_simulator_sends_it(self):
        raw = socket.create_connection(("127.0.0.1", self.proxy_port), timeout=10)
        raw.sendall(("CONNECT my-site.test:%d HTTP/1.1\r\nHost: my-site.test\r\n\r\n" % self.site_port).encode())
        self.assertIn(b"200", raw.recv(4096))
        raw.sendall(b"GET /redirect HTTP/1.1\r\nHost: my-site.test\r\n\r\n")
        first = raw.recv(4096)
        self.assertIn(b"302", first)
        raw.sendall(b"GET /nope HTTP/1.1\r\nHost: my-site.test\r\n\r\n")
        self.assertIn(b"404", raw.recv(4096))
        raw.close()
        time.sleep(0.2)
        entries = self.recorder.since(0)[0]
        self.assertEqual([(e["method"], e.get("status"), e["via"]) for e in entries],
                         [("GET", 302, "proxy tunnel, plain http"), ("GET", 404, "proxy tunnel, plain http")])
        self.assertEqual(entries[0]["url"], "http://my-site.test:%d/redirect" % self.site_port)

    def test_an_encrypted_tunnel_is_passed_on_unread(self):
        echo = socket.socket()
        echo.bind(("127.0.0.1", 0))
        echo.listen(1)
        got = []

        def serve():
            peer, _ = echo.accept()
            got.append(peer.recv(4096))
            peer.sendall(b"\x16answer")
            peer.close()
        threading.Thread(target=serve, daemon=True).start()
        raw = socket.create_connection(("127.0.0.1", self.proxy_port), timeout=10)
        raw.sendall(("CONNECT 127.0.0.1:%d HTTP/1.1\r\n\r\n" % echo.getsockname()[1]).encode())
        self.assertIn(b"200", raw.recv(4096))
        raw.sendall(b"\x16\x03\x01 secret hello")
        self.assertEqual(raw.recv(4096), b"\x16answer")
        raw.close()
        echo.close()
        time.sleep(0.3)
        entry = self.recorder.since(0)[0][-1]
        self.assertEqual(got, [b"\x16\x03\x01 secret hello"])
        self.assertEqual((entry["method"], entry["encrypted"]), ("CONNECT", True))
        self.assertNotIn("status", entry)
        self.assertNotIn("secret", json.dumps(entry))

    def test_the_mac_proxy_setting_is_read_and_the_commands_are_apples_own(self):
        on = "<dictionary> {\n  HTTPEnable : 1\n  HTTPPort : 8899\n  HTTPProxy : 127.0.0.1\n}\n"
        self.assertTrue(B.proxy_points_here(on, 8899))
        self.assertFalse(B.proxy_points_here(on, 9000))
        self.assertFalse(B.proxy_points_here("<dictionary> {\n  HTTPEnable : 0\n}\n", 8899))
        self.recorder.port = 8899
        self.assertEqual(self.recorder.system_proxy(lambda command, timeout: (0, on.encode())), "on")
        self.assertEqual(self.recorder.system_proxy(lambda command, timeout: (1, b"")), "unknown")
        services = B.network_services(lambda command, timeout: (0, b"An asterisk (*) denotes that a network service is disabled.\nWi-Fi\n*Old\nEthernet\n"))
        self.assertEqual(services, ["Wi-Fi", "Ethernet"])
        self.assertEqual(B.system_proxy_commands("on", 8899, ["Wi-Fi"]),
                         [["networksetup", "-setwebproxy", "Wi-Fi", "127.0.0.1", "8899"], ["networksetup", "-setsecurewebproxy", "Wi-Fi", "127.0.0.1", "8899"]])
        self.assertEqual(B.system_proxy_commands("off", 8899, ["Wi-Fi"]),
                         [["networksetup", "-setwebproxystate", "Wi-Fi", "off"], ["networksetup", "-setsecurewebproxystate", "Wi-Fi", "off"]])

    def test_the_records_are_only_given_out_with_the_bridge_key(self):
        rig = Rig()
        self.addCleanup(rig.close)
        self.assertEqual(rig.call("GET", "/bridge/traffic")[1]["recording"], False)
        rig.bridge.recorder = self.recorder
        self.through_proxy("GET", "/ok")
        self.through_proxy("GET", "/missing.png")
        self.assertEqual(rig.call("GET", "/bridge/traffic", key=None)[0], 401)
        status, answer = rig.call("GET", "/bridge/traffic?since=1")
        self.assertEqual(status, 200)
        self.assertEqual((answer["recording"], answer["next"], [e["status"] for e in answer["entries"]]), (True, 2, [404]))
        self.assertIn(answer["system_proxy"], ("on", "off", "unknown"))
        self.assertEqual(rig.call("GET", "/bridge/info")[1]["traffic_recorder"]["port"], self.proxy_port)
        self.assertEqual(rig.call("DELETE", "/bridge/traffic")[1]["entries"], [])

if __name__ == "__main__":
    unittest.main(verbosity=2)
