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
import ssl
import sys
import tempfile
import threading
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

    def log_message(self, *args):
        pass

    def _answer(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"{}") if length else None
        FakeDriver.seen.append((self.command, self.path, body, self.headers.get("Authorization")))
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


if __name__ == "__main__":
    unittest.main(verbosity=2)
