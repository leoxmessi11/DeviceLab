#!/usr/bin/env python3
"""DeviceLab native lab: five genuine Android systems (Google's Android Emulator) at the same time, each with its
own profile, its own copy of the native DeviceLab Probe app, its own Chrome, its own records.

What it does, per device, all five at once:
  1. Creates and starts an Android 14 emulator (a virtual phone; never presented as the maker's hardware).
  2. Applies the profile: screen size and density (Android's own wm settings), app language (Android's per-app
     language setting), time zone, test location (the emulator's GPS), sensor values and battery level (the
     emulator's virtual sensors), and puts a test photo in its gallery.
  3. Installs the app and asks Android for its permissions: Android shows its own prompts and the lab taps
     "Allow" by script (recorded as scripted, never as a person). Health permissions go through Health Connect's
     screen when possible, otherwise through "pm grant" (recorded as such).
  4. Runs every test in the app and reads the report (also sent to the test website).
  5. Checks that what the app read matches what the lab set (screen, language, time zone, location, sensors,
     battery), and lists every difference between the profile and the real system (maker, model).
  6. Touch: scripted swipes and taps through adb (software path), a swipe written into the touchscreen driver,
     and a replay of a recorded swipe; checks how the app classified each. No gesture is called human.
  7. App lifecycle: background, background job, return, rotation, process death and restore.
  8. Error handling: a network check against a closed port must fail cleanly while the app keeps running.
  9. Chrome on the same phone (through Google's ChromeDriver): the /inspect page, automation touch, simulated touch,
     page lifecycle; the test website's own per-device report.
Results: <out>/native-lab.json, <out>/native-lab.log ("LAB [RESULT] device | check | evidence" lines), screenshots.

Needs: ANDROID_HOME with the emulator, platform-tools, the system image below, the APK, the test website on
port 8765, and (for Chrome) ChromeDriver 113 at --chromedriver.
"""
import argparse
import json
import contextlib
import math
import os
import re
import subprocess
import sys
import threading
import time
import urllib.request
import xml.etree.ElementTree as ET
import zlib
import struct

IMAGE = "system-images;android-34;google_apis;x86_64"
PKG = "com.devicelab.probe"
ACT = PKG + "/.MainActivity"
SITE = "http://127.0.0.1:8765"

# The five devices. Screen figures are the makers' published panels; density = round(CSS pixel ratio x 160).
# Device 5 is configurable: pass --device5 '{"name": ..., "width": ..., ...}'.
PROFILES = [
    {"id": "samsung", "name": "Samsung Galaxy S25 Ultra", "maker": "Samsung", "width": 1440, "height": 3120, "density": 600,
     "locale": "ko-KR", "tz": "Asia/Seoul", "city": "Seoul", "lat": 37.5665, "lon": 126.9780, "os_of_real_phone": "Android 15 (One UI 7)"},
    {"id": "pixel", "name": "Google Pixel 9 Pro", "maker": "Google", "width": 1280, "height": 2856, "density": 480,
     "locale": "en-US", "tz": "America/Los_Angeles", "city": "San Francisco", "lat": 37.7749, "lon": -122.4194, "os_of_real_phone": "Android 14"},
    {"id": "xiaomi", "name": "Xiaomi 15 Ultra", "maker": "Xiaomi", "width": 1440, "height": 3200, "density": 560,
     "locale": "zh-CN", "tz": "Asia/Shanghai", "city": "Shenzhen", "lat": 22.5431, "lon": 114.0579, "os_of_real_phone": "Android 15 (HyperOS 2)"},
    {"id": "vivo", "name": "vivo X200 Pro", "maker": "vivo", "width": 1260, "height": 2800, "density": 480,
     "locale": "hi-IN", "tz": "Asia/Kolkata", "city": "Mumbai", "lat": 19.0760, "lon": 72.8777, "os_of_real_phone": "Android 15 (OriginOS 5)"},
    {"id": "device5", "name": "Configurable Android device", "maker": "(configurable)", "width": 1080, "height": 2400, "density": 420,
     "locale": "de-DE", "tz": "Europe/Berlin", "city": "Berlin", "lat": 52.5200, "lon": 13.4050, "os_of_real_phone": "(configurable)"},
]

# IANA "link" names: the same zone under its older name (browsers' ICU data still reports some old names)
TZ_ALIASES = {"Asia/Calcutta": "Asia/Kolkata", "Asia/Saigon": "Asia/Ho_Chi_Minh", "Asia/Katmandu": "Asia/Kathmandu",
              "Asia/Rangoon": "Asia/Yangon", "Europe/Kiev": "Europe/Kyiv", "America/Buenos_Aires": "America/Argentina/Buenos_Aires"}


def same_tz(a, b):
    return a is not None and TZ_ALIASES.get(a, a) == TZ_ALIASES.get(b, b)


LOCK = threading.Lock()
LOG = []


def say(line):
    with LOCK:
        LOG.append(line)
        print(line, flush=True)


def run(cmd, timeout=60, input_bytes=None):
    try:
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout, input=input_bytes)
        return p.returncode, p.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return 124, "timed out after %d s" % timeout
    except Exception as e:  # noqa: BLE001
        return 1, str(e)


def http(url, data=None, method=None, timeout=60):
    body = None if data is None else json.dumps(data).encode()
    req = urllib.request.Request(url, data=body, method=method or ("POST" if data is not None else "GET"),
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        try:
            return json.loads(e.read() or b"{}")
        except Exception:  # noqa: BLE001
            return {"error": "HTTP %d" % e.code}


def png(width, height, rgb):
    raw = b"".join(b"\x00" + bytes(rgb) * width for _ in range(height))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


class Device:
    def __init__(self, lab, profile, index):
        self.lab, self.p, self.i = lab, profile, index
        self.port = 5554 + 2 * index
        self.serial = "emulator-%d" % self.port
        self.avd = "native-" + profile["id"]
        self.checks = []
        self.data = {"profile": profile, "serial": self.serial, "avd": self.avd}
        self.proc = None
        self.times = {}

    # ---- helpers
    def adb(self, *args, timeout=60, input_bytes=None):
        return run([self.lab.adb, "-s", self.serial] + list(args), timeout, input_bytes)

    def sh(self, command, timeout=60):
        return self.adb("shell", command, timeout=timeout)

    def check(self, name, result, evidence, row=None):
        self.checks.append({"check": name, "result": result, "evidence": evidence, "row": row})
        say("LAB [%s] %s | %s | %s" % (result, self.p["name"], name, evidence if isinstance(evidence, str) else json.dumps(evidence)[:600]))

    def app_file(self, name):
        code, out = self.adb("exec-out", "run-as", PKG, "cat", "files/" + name, timeout=30)
        return out if code == 0 else ""

    def app_jsonl(self, name):
        out = []
        for line in self.app_file(name).splitlines():
            try:
                out.append(json.loads(line))
            except Exception:  # noqa: BLE001
                pass
        return out

    def screenshot(self, name):
        path = os.path.join(self.lab.out, "native-%s-%s.png" % (self.p["id"], name))
        try:
            with open(path, "wb") as f:
                subprocess.run([self.lab.adb, "-s", self.serial, "exec-out", "screencap", "-p"], stdout=f, timeout=40)
            return os.path.basename(path)
        except Exception as e:  # noqa: BLE001
            return "screenshot failed: %s" % e

    def start_app(self, *extras):
        return self.sh("am start -n %s %s" % (ACT, " ".join(extras)))

    # ---- 1. emulator
    def create(self):
        avdmanager = os.path.join(self.lab.sdk, "cmdline-tools", "latest", "bin", "avdmanager")
        code, out = run([avdmanager, "create", "avd", "--force", "-n", self.avd, "-k", self.lab.image, "--device", "pixel_6"], 300, b"no\n")
        if code != 0:
            raise RuntimeError("avdmanager: " + out[-300:])
        home = os.environ.get("ANDROID_AVD_HOME") or os.path.expanduser("~/.android/avd")
        cfg = os.path.join(home, self.avd + ".avd", "config.ini")
        keep = [l for l in open(cfg).read().splitlines() if not l.split("=")[0].strip() in
                ("hw.ramSize", "disk.dataPartition.size", "hw.camera.back", "hw.camera.front", "hw.gps", "hw.audioInput", "hw.keyboard")]
        keep += ["hw.ramSize=%d" % self.lab.memory, "disk.dataPartition.size=2G", "hw.camera.back=emulated", "hw.camera.front=none",
                 "hw.gps=yes", "hw.audioInput=yes", "hw.keyboard=no"]
        open(cfg, "w").write("\n".join(keep) + "\n")

    def boot(self):
        emulator = os.path.join(self.lab.sdk, "emulator", "emulator")
        log = open(os.path.join(self.lab.out, "emulator-%s.log" % self.p["id"]), "w")
        self.proc = subprocess.Popen([emulator, "-avd", self.avd, "-port", str(self.port), "-no-window", "-no-audio",
                                      "-no-boot-anim", "-no-snapshot", "-no-metrics", "-gpu", "swiftshader_indirect",
                                      "-memory", str(self.lab.memory), "-cores", str(self.lab.cores)], stdout=log, stderr=subprocess.STDOUT)
        t0 = time.time()
        while time.time() - t0 < self.lab.boot_seconds:
            if self.proc.poll() is not None:
                raise RuntimeError("the emulator stopped by itself (exit %s)" % self.proc.returncode)
            code, out = self.sh("getprop sys.boot_completed", timeout=15)
            if out.strip() == "1":
                self.times["booted_s"] = round(time.time() - t0)
                # let the new system settle: wait until the package service answers quickly, then a little more
                t1 = time.time()
                while time.time() - t1 < 240:
                    a = time.time()
                    code, out = self.sh("cmd package list packages com.android.chrome", timeout=30)
                    if code == 0 and "chrome" in out and time.time() - a < 5:
                        break
                    time.sleep(10)
                time.sleep(30)
                self.times["settled_s"] = round(time.time() - t0)
                return
            time.sleep(5)
        raise RuntimeError("not booted after %d s" % self.lab.boot_seconds)

    # ---- 2. profile
    def configure(self):
        p = self.p
        for c in ["settings put global window_animation_scale 0", "settings put global transition_animation_scale 0",
                  "settings put global animator_duration_scale 0", "svc power stayon true", "locksettings set-disabled true",
                  "input keyevent 82", "settings put system accelerometer_rotation 0", "settings put system user_rotation 0",
                  "settings put global auto_time_zone 0"]:
            self.sh(c)
        self.sh("wm size %dx%d" % (p["width"], p["height"]))
        self.sh("wm density %d" % p["density"])
        self.adb("root", timeout=30)
        time.sleep(3)
        self.adb("wait-for-device", timeout=60)
        # system language: Android's own persisted locale setting, then a restart of the Android framework so every
        # app (Chrome too) starts in it; the per-app language setting is applied as well, at install
        self.sh("setprop persist.sys.locale %s" % p["locale"])
        self.sh("stop; sleep 2; setprop sys.boot_completed 0; start", timeout=60)
        time.sleep(20)
        t1 = time.time()
        while time.time() - t1 < 300:
            a = time.time()
            if self.sh("getprop sys.boot_completed", timeout=15)[1].strip() == "1":
                code, out = self.sh("cmd package list packages com.android.chrome", timeout=30)
                if code == 0 and "chrome" in out and time.time() - a < 5:
                    break
            time.sleep(5)
        time.sleep(15)
        self.sh("input keyevent 82")
        self.times["locale_restart_s"] = round(time.time() - t1 + 20)
        tz_cmd = self.sh("cmd time_zone_detector suggest_manual_time_zone --zone_id %s" % p["tz"])[1].strip()
        self.sh("setprop persist.sys.timezone %s" % p["tz"])
        self.adb("emu", "geo", "fix", str(p["lon"]), str(p["lat"]))
        k = self.i + 1
        self.sensor_set = {"acceleration": [round(0.1 * k, 2), 9.5, round(0.2 * k, 2)],
                           "magnetic-field": [round(10.0 + k, 2), -5.0, 30.0], "light": [100.0 + k]}
        for name, vals in self.sensor_set.items():
            self.adb("emu", "sensor", "set", name, ":".join(str(v) for v in vals))
        self.battery_set = 40 + k
        self.adb("emu", "power", "ac", "off")
        self.adb("emu", "power", "status", "discharging")
        self.adb("emu", "power", "capacity", str(self.battery_set))
        img = os.path.join(self.lab.out, "devicelab-test-%s.png" % p["id"])
        open(img, "wb").write(png(64, 48, (40 * k % 256, 120, 200)))
        self.photo_setup(img)
        self.adb("reverse", "tcp:8765", "tcp:8765")
        size = self.sh("wm size")[1]
        dens = self.sh("wm density")[1]
        self.data["system"] = {"wm_size": size.strip(), "wm_density": dens.strip(), "timezone_prop": self.sh("getprop persist.sys.timezone")[1].strip(), "locale_prop": self.sh("getprop persist.sys.locale")[1].strip(),
                               "timezone_command": tz_cmd, "android": self.sh("getprop ro.build.version.release")[1].strip(),
                               "sdk": self.sh("getprop ro.build.version.sdk")[1].strip(), "model": self.sh("getprop ro.product.model")[1].strip(),
                               "manufacturer": self.sh("getprop ro.product.manufacturer")[1].strip(), "qemu": self.sh("getprop ro.kernel.qemu")[1].strip() or self.sh("getprop ro.boot.qemu")[1].strip()}

    def photo_setup(self, img):
        """Adds the lab's test photo to Android's media library the way an app would: an entry through the media
        provider (content insert), then the picture's bytes written into it (content write)."""
        name = "devicelab-test-%s.png" % self.p["id"]
        self.adb("push", img, "/data/local/tmp/" + name)
        steps = {}
        steps["insert"] = self.sh("content insert --uri content://media/external_primary/images/media --bind _display_name:s:%s "
                                  "--bind mime_type:s:image/png --bind relative_path:s:Pictures/" % name, timeout=60)[1].strip()
        found = self.sh("content query --uri content://media/external_primary/images/media --projection _id:_display_name "
                        "--where \"_display_name='%s'\"" % name, timeout=60)[1]
        m = re.search(r"_id=(\d+)", found)
        if m:
            uri = "content://media/external_primary/images/media/" + m.group(1)
            steps["write"] = self.sh("content write --uri %s < /data/local/tmp/%s" % (uri, name), timeout=60)[1].strip()
            steps["uri"] = uri
        else:
            # fallback: copy into Pictures and ask the media scanner
            self.sh("cp /data/local/tmp/%s /sdcard/Pictures/%s" % (name, name))
            steps["scan"] = self.sh("content call --uri content://media --method scan_volume --arg external_primary", timeout=90)[1].strip()[:200]
        steps["listed"] = self.sh("content query --uri content://media/external_primary/images/media --projection _display_name:_size "
                                  "--where \"_display_name='%s'\"" % name, timeout=60)[1].strip()[:300]
        self.data["photo_setup"] = steps

    # ---- 2b. fingerprint (the emulator's virtual sensor)
    def enrolled_fingers(self):
        out = self.sh("dumpsys fingerprint", timeout=30)[1]
        return sum(int(x) for x in re.findall(r'"count"\s*:\s*(\d+)', out))

    def enroll_fingerprint(self):
        """Enrols one test fingerprint the way a person would, through Android's own Settings screens: a test PIN
        first (Android requires one), then the enrolment screens, pressing the emulator's virtual sensor
        (adb emu finger touch 1) whenever Android asks for a finger. The Settings app is shown in English (its own
        per-app language) so the lab can read its buttons; the rest of the phone keeps the profile's language."""
        rec = {"pin": "1234 (test PIN set with locksettings)", "rounds": []}
        self.data["fingerprint_enrolment"] = rec
        rec["set_pin"] = self.sh("locksettings set-pin 1234", timeout=30)[1].strip()[:200]
        self.sh("cmd locale set-app-locales com.android.settings --user 0 --locales en-US")
        self.sh("am force-stop com.android.settings")
        rec["start"] = self.sh("am start -a android.settings.FINGERPRINT_ENROLL", timeout=30)[1].strip()[:200]
        time.sleep(4)
        touches = 0
        for k in range(45):
            if self.enrolled_fingers() > 0 and "com.android.settings" not in self.sh("dumpsys window | grep mCurrentFocus", timeout=30)[1]:
                break
            root = self.ui()
            nodes = list(root.iter("node")) if root is not None else []
            texts = [n.get("text") for n in nodes if n.get("text")]
            low = " ".join(texts).lower()
            step = {"texts": texts[:12]}
            if self.answer_not_responding(nodes):
                step["did"] = "answered 'not responding' with Wait"
            elif any(n.get("class") == "android.widget.EditText" or "password_entry" in (n.get("resource-id") or "") for n in nodes):
                self.sh("input text 1234"); self.sh("input keyevent 66")
                step["did"] = "typed the test PIN"
                time.sleep(3)
            elif re.search(r"touch the sensor|lift, then touch|put your finger|place your finger|keep lifting|touch & hold|lift your finger|touch it again|sensor on the back", low):
                self.adb("emu", "finger", "touch", "1"); time.sleep(1.2)
                self.adb("emu", "finger", "remove", "1"); time.sleep(1.2)
                touches += 1
                step["did"] = "pressed the virtual sensor with finger 1 (press %d)" % touches
            else:
                target = None
                for want in ("More", "I agree", "Agree", "Next", "Continue", "Start", "Done", "OK"):
                    target = next((n for n in nodes if (n.get("text") or "").strip().lower() == want.lower() and n.get("enabled") != "false"), None)
                    if target is not None:
                        break
                if target is not None and self.center(target):
                    self.sh("input tap %d %d" % self.center(target))
                    step["did"] = "tapped '%s'" % target.get("text")
                    time.sleep(2.5)
                else:
                    # the sensor screen sometimes shows only a picture: press the sensor anyway
                    self.adb("emu", "finger", "touch", "1"); time.sleep(1.2)
                    self.adb("emu", "finger", "remove", "1"); time.sleep(1.2)
                    touches += 1
                    step["did"] = "no button found; pressed the virtual sensor (press %d)" % touches
            rec["rounds"].append(step)
            if k in (0, 3, 8):
                self.screenshot("fingerprint-enrol-%d" % k)
        rec["virtual_sensor_presses"] = touches
        rec["enrolled_fingers"] = self.enrolled_fingers()
        self.screenshot("fingerprint-enrolled")
        self.sh("input keyevent 3")
        rec["settings_language_reset"] = self.sh("cmd locale set-app-locales com.android.settings --user 0 --locales ''")[1].strip()[:200]
        return rec["enrolled_fingers"] > 0

    def fingerprint_test(self):
        """Android's own fingerprint prompt in the app: first a finger that is not enrolled (must be refused),
        then the enrolled one (must be accepted)."""
        enrolled = self.data.get("fingerprint_enrolled")
        app = self.data.get("biometric_in_app") or {}
        if not enrolled:
            self.check("Permission: biometric", app.get("result", "PARTIAL"),
                       dict({k: v for k, v in app.items() if k not in ("result", "ms")},
                            lab_enrolment=self.data.get("fingerprint_enrolment"),
                            why="the lab could not enrol a test fingerprint, so Android's prompt was not tried"), row="Permission testing")
            return
        before = len(self.app_jsonl("biometric.jsonl"))
        self.start_app("--es step", "bio"); time.sleep(4)
        shot = self.screenshot("fingerprint-prompt")
        self.adb("emu", "finger", "touch", "2"); time.sleep(1.5); self.adb("emu", "finger", "remove", "2"); time.sleep(2.5)
        mid = self.app_jsonl("biometric.jsonl")[before:]
        self.adb("emu", "finger", "touch", "1"); time.sleep(1.5); self.adb("emu", "finger", "remove", "1"); time.sleep(3)
        ev = self.app_jsonl("biometric.jsonl")[before:]
        names = [e.get("event") for e in ev]
        refused = "failed" in [e.get("event") for e in mid]
        accepted = "succeeded" in names[len(mid):]
        ok = "prompt shown" in names and refused and accepted
        self.data["fingerprint_test"] = ev
        self.check("Permission: biometric", "PASS" if ok else ("PARTIAL" if accepted or refused else "FAIL"),
                   {"android_status_in_app": app.get("biometric_status"), "prompt": "Android's BiometricPrompt, strong biometrics only",
                    "unenrolled_finger_2": "refused" if refused else "not refused",
                    "enrolled_finger_1": "accepted" if accepted else "not accepted",
                    "events": ["%s %s" % (e.get("event"), e.get("text") or "") for e in ev][:10], "screenshot": shot,
                    "screenshot_note": "Android blanks screenshots of its fingerprint prompt (a secure window), so that picture is black; the events above are Android's own answers",
                    "sensor": "the emulator's virtual fingerprint sensor, pressed by the lab (adb emu finger touch); no person, no real finger"},
                   row="Permission testing")

    # ---- 2c. physical activity (ACTIVITY_RECOGNITION) through Google Play services
    def activity_test(self):
        """1) Without the permission, Google Play services must refuse activity recognition. 2) With it, it must accept
        and send answers. 3) The lab then feeds a walking-like rhythm into the emulator's accelerometer (simulated
        motion, labelled as such) and records what Play services reports."""
        app = self.data.get("motion_in_app") or {}
        perm = "android.permission.ACTIVITY_RECOGNITION"
        def requests():
            return self.app_jsonl("activity-request.jsonl")
        def answers():
            return self.app_jsonl("activity.jsonl")
        r0 = len(requests())
        # 1. permission taken away (Android ends the app when a permission is revoked)
        self.sh("pm revoke %s %s" % (PKG, perm)); time.sleep(2)
        self.start_app("--es step", "ar"); time.sleep(12)
        without = requests()[r0:]
        self.start_app("--es step", "ar-stop"); time.sleep(2)
        # 2. permission back (originally granted through Android's prompt; restored here with pm grant)
        self.sh("pm grant %s %s" % (PKG, perm)); time.sleep(2)
        r1, a1 = len(requests()), len(answers())
        self.start_app("--es step", "ar"); time.sleep(10)
        with_perm = requests()[r1:]
        t_still = time.time()
        waited = 0
        while waited < 90 and len(answers()) <= a1:
            time.sleep(5); waited += 5
        time.sleep(30)
        still_answers = answers()[a1:]
        # 3. walking-like rhythm into the virtual accelerometer: about 2 steps a second for 90 s
        a2 = len(answers())
        base = self.sensor_set.get("acceleration", [0.0, 9.5, 0.0])
        t0 = time.time()
        while time.time() - t0 < 90:
            t = time.time() - t0
            y = 9.8 + 3.2 * math.sin(2 * math.pi * 2.0 * t)
            x = 0.9 * math.sin(2 * math.pi * 1.0 * t)
            z = 1.2 * math.cos(2 * math.pi * 2.0 * t)
            self.adb("emu", "sensor", "set", "acceleration", "%.2f:%.2f:%.2f" % (x, y, z), timeout=10)
            time.sleep(0.08)
        self.adb("emu", "sensor", "set", "acceleration", ":".join(str(v) for v in base))
        time.sleep(20)
        walk_answers = answers()[a2:]
        self.start_app("--es step", "ar-stop"); time.sleep(2)
        refused = bool(without) and not any(x.get("accepted_by_play_services") for x in without if x.get("request") != "play services check")
        accepted = any(x.get("accepted_by_play_services") for x in with_perm if x.get("request") == "activity updates")
        got = still_answers + walk_answers
        tops = lambda xs: sorted({x.get("most_probable") or ("%s %s" % (x.get("activity"), x.get("transition"))) for x in xs})
        self.data["activity_recognition"] = {"without_permission": without, "with_permission": with_perm,
                                             "answers_while_still": still_answers, "answers_while_walking_rhythm": walk_answers}
        ok = refused and accepted and bool(got)
        ev = {"accelerometer": app.get("accelerometer"), "gyroscope": app.get("gyroscope"),
              "step_counter": "not on this device (Google's Android Emulator has no step counter)",
              "without_permission": [("%s: %s" % (x.get("request"), "accepted" if x.get("accepted_by_play_services") else (x.get("error") or "refused")))
                                     for x in without if x.get("request") != "play services check"],
              "with_permission": [("%s: %s" % (x.get("request"), "accepted" if x.get("accepted_by_play_services") else x.get("error")))
                                  for x in with_perm if x.get("request") != "play services check"],
              "play_services_status": next((x.get("play_services_status") for x in with_perm if x.get("request") == "play services check"), None),
              "answers_while_still": "%d: %s" % (len(still_answers), tops(still_answers)),
              "answers_during_walking_rhythm": "%d: %s" % (len(walk_answers), tops(walk_answers)),
              "how": "Google Play services' activity recognition (needs ACTIVITY_RECOGNITION). The walking rhythm is simulated "
                     "accelerometer input fed by the lab into the emulator, not a person walking.",
              "how_granted": {"ACTIVITY_RECOGNITION": (self.data.get("runtime_granted_by") or {}).get("ACTIVITY_RECOGNITION", "?")
                              + "; revoked and restored with pm revoke / pm grant for this check"}}
        self.check("Permission: motion sensors", "PASS" if ok else ("PARTIAL" if accepted or got else "FAIL"), ev, row="Permission testing")

    # ---- 3. app and permissions
    def install(self):
        code, out = self.adb("install", "-r", self.lab.apk, timeout=240)
        if "Success" not in out:
            raise RuntimeError("install failed: " + out[-300:])
        for app in (PKG, "com.android.chrome"):
            self.sh("cmd locale set-app-locales %s --user 0 --locales %s" % (app, self.p["locale"]))
        self.start_app("--es device", self.p["id"], "--es label", "'%s profile'" % self.p["name"], "--es server", "http://localhost:8765")
        time.sleep(4)
        # Security: the app's screen can be started by any app on the phone, so it must not let a stranger choose where
        # its report goes. 198.51.100.7 is a documentation-only address (RFC 5737): nothing is ever sent there.
        self.start_app("--es server", "http://198.51.100.7:8765"); time.sleep(2)
        self.start_app("--es step", "net", "--es target", "http://198.51.100.7:9"); time.sleep(2)
        refused = self.app_jsonl("refused.jsonl")
        prefs = self.adb("exec-out", "run-as", PKG, "cat", "shared_prefs/lab.xml", timeout=30)[1]
        kept = "localhost:8765" in prefs and "198.51.100.7" not in prefs
        net_file = self.app_file("net-check.json").strip()   # a missing file reads as cat's error text, not as a result
        tried = not net_file.startswith("{")
        self.check("Security: the app refuses a report server or network target that is not on this phone",
                   "PASS" if len(refused) == 2 and kept and tried else "FAIL",
                   {"refusals_logged_by_the_app": [{"what": x.get("what"), "value": x.get("value")} for x in refused],
                    "saved_server_still_the_lab": kept, "no_network_check_was_started": tried, "network_result_file": net_file[:120],
                    "note": "sent as intent extras, the same way another app on the phone could"}, row="Security")

    def ui(self):
        with self.lab.ui_slots:
            self.sh("uiautomator dump /sdcard/ui.xml", timeout=60)
            code, out = self.adb("exec-out", "cat", "/sdcard/ui.xml", timeout=20)
        try:
            return ET.fromstring(out[out.find("<?xml"):] if "<?xml" in out else out)
        except Exception:  # noqa: BLE001
            return None

    @staticmethod
    def center(node):
        m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
        if not m:
            return None
        a, b, c, d = map(int, m.groups())
        return (a + c) // 2, (b + d) // 2

    def answer_prompts(self, packages, ids, texts, rounds=30, each_text_once=False):
        """Taps Android's own permission prompts by script. Returns what each prompt said and what was tapped.
        each_text_once: never tap the same label twice (a switch tapped twice would turn off again)."""
        answered, quiet, used = [], 0, set()
        for _ in range(rounds):
            root = self.ui()
            if root is None:
                time.sleep(2)
                continue
            nodes = list(root.iter("node"))
            if self.answer_not_responding(nodes):
                answered.append({"prompt": "Android: a process isn't responding", "tapped": "Wait"})
                time.sleep(3)
                continue
            mine = [n for n in nodes if any(pk in (n.get("package") or "") for pk in packages)]
            if not mine:
                quiet += 1
                if quiet >= 3:
                    break
                time.sleep(2)
                continue
            quiet = 0
            message = " ".join(n.get("text") for n in mine if n.get("text") and (n.get("resource-id") or "").endswith(("permission_message", "title")))
            target = None
            for rid in ids:
                target = next((n for n in mine if (n.get("resource-id") or "").endswith(rid) and n.get("enabled") == "true"), None)
                if target is not None:
                    break
            if target is None:
                for t in texts:
                    if each_text_once and t in used:
                        continue
                    target = next((n for n in mine if (n.get("text") or "").strip().lower() == t.lower()), None)
                    if target is not None:
                        used.add(t)
                    if target is not None:
                        break
            if target is None:
                answered.append({"prompt": message or "(no text)", "tapped": None})
                break
            xy = self.center(target)
            self.sh("input tap %d %d" % xy)
            answered.append({"prompt": message or "(no text)", "tapped": target.get("text") or target.get("resource-id")})
            time.sleep(1.5)
        return answered

    def answer_not_responding(self, nodes=None):
        """Android shows "<process> isn't responding" when a slow system falls behind; the lab answers Wait
        (never "Close app") and records it."""
        if nodes is None:
            focus = self.sh("dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'", timeout=30)[1]
            if "Not Responding" not in focus:
                return False
            root = self.ui()
            nodes = list(root.iter("node")) if root is not None else []
        if not any("isn't responding" in (n.get("text") or "") or "not responding" in (n.get("text") or "").lower() for n in nodes):
            return False
        wait = next((n for n in nodes if (n.get("resource-id") or "").endswith("aerr_wait") or (n.get("text") or "") == "Wait"), None)
        if wait is None:
            return False
        self.sh("input tap %d %d" % self.center(wait))
        self.data.setdefault("not_responding_answered", 0)
        self.data["not_responding_answered"] += 1
        return True

    def granted(self):
        out = self.sh("dumpsys package %s" % PKG, timeout=40)[1]
        g = {}
        for m in re.finditer(r"(android\.permission\.[A-Za-z_.]+): granted=(true|false)", out):
            g[m.group(1)] = m.group(2) == "true"
        return g

    def permissions(self):
        self.start_app("--es step", "perms")
        time.sleep(3)
        prompts = self.answer_prompts(["permissioncontroller"],
                                      ["permission_allow_foreground_only_button", "permission_allow_all_button", "permission_allow_button"],
                                      ["Allow", "While using the app", "Allow all"])
        g = self.granted()
        runtime = [p for p in ["CAMERA", "RECORD_AUDIO", "ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION", "READ_MEDIA_IMAGES", "READ_CONTACTS",
                               "WRITE_CONTACTS", "POST_NOTIFICATIONS", "BLUETOOTH_CONNECT", "BLUETOOTH_SCAN", "NEARBY_WIFI_DEVICES",
                               "ACTIVITY_RECOGNITION", "BODY_SENSORS"]]
        via_prompt = [p for p in runtime if g.get("android.permission." + p)]
        self.data["permission_prompts"] = prompts
        granted_by = {p: "Android's prompt, tapped by the lab's script" for p in via_prompt}
        for p in runtime:
            if p not in via_prompt:
                self.sh("pm grant %s android.permission.%s" % (PKG, p))
                granted_by[p] = "the lab's 'pm grant' command (the prompt was not completed)"
        self.data["runtime_granted_by"] = granted_by
        self.sh("input keyevent 4")
        self.check("Android's own permission prompts appear and are answered (by script)",
                   "PASS" if len(via_prompt) == len(runtime) else ("PARTIAL" if via_prompt else "FAIL"),
                   "%d prompts shown by Android and tapped by the lab's script; granted through them: %d of %d (%s)%s" % (
                       len([a for a in prompts if a["tapped"]]), len(via_prompt), len(runtime), ", ".join(via_prompt),
                       "" if len(via_prompt) == len(runtime) else "; not granted: " + ", ".join(p for p in runtime if p not in via_prompt)),
                   row="Permission testing")
        # Health Connect
        self.start_app("--es step", "health")
        time.sleep(5)
        hc_prompts = self.answer_prompts(["healthconnect", "permissioncontroller"], [], ["Get started", "Continue", "Allow all", "Allow"],
                                         rounds=8, each_text_once=True)
        self.screenshot("health-prompt")
        self.sh("input keyevent 4")
        g = self.granted()
        health = [p for p in g if ".health." in p]
        hc_ok = [p for p in health if g[p]]
        how = "Health Connect's own screen, tapped by script"
        if len(hc_ok) < 8:
            for p in ["READ_STEPS", "WRITE_STEPS", "READ_HEART_RATE", "WRITE_HEART_RATE", "READ_SLEEP", "WRITE_SLEEP", "READ_EXERCISE", "WRITE_EXERCISE"]:
                self.sh("pm grant %s android.permission.health.%s" % (PKG, p))
            how = "the lab's 'pm grant' command (Health Connect's screen was not completed by script)"
            g = self.granted()
            hc_ok = [p for p in g if ".health." in p and g[p]]
        self.data["health_permission_path"] = {"prompts": hc_prompts, "granted_by": how, "granted": hc_ok}
        self.data["granted"] = g

    def run_tests(self):
        self.lab.server_mark(self.p["id"])
        self.start_app("--es step", "run")
        t0 = time.time()
        report = None
        while time.time() - t0 < 600:
            time.sleep(6)
            self.answer_not_responding()
            text = self.app_file("report.json")
            if text.strip():
                try:
                    r = json.loads(text)
                    if "report_upload" in r:
                        report = r
                        break
                except Exception:  # noqa: BLE001
                    pass
        self.times["tests_s"] = round(time.time() - t0)
        self.screenshot("after-tests")
        if report is None:
            self.data["app_progress"] = self.app_jsonl("progress.jsonl")[-40:]
            raise RuntimeError("the app's test run did not finish in 600 s; last app lines: %s %s" % (
                [x.get("line") for x in self.data["app_progress"][-4:]], self.app_file("report-error.txt")[:300]))
        self.data["report"] = report
        self.camera_jpeg()
        return report

    def camera_jpeg(self):
        path = os.path.join(self.lab.out, "native-%s-camera.jpg" % self.p["id"])
        try:
            with open(path, "wb") as f:
                subprocess.run([self.lab.adb, "-s", self.serial, "exec-out", "run-as", PKG, "cat", "files/camera.jpg"], stdout=f, timeout=30)
            if os.path.getsize(path) < 100:
                os.remove(path)
        except Exception:  # noqa: BLE001
            pass

    # ---- 4. compare what the app read with what the lab set
    def verify(self, r):
        p, sysinfo = self.p, self.data.get("system", {})
        env, dev, disp, loc = r.get("environment", {}), r.get("device", {}), r.get("display", {}), r.get("locale", {})
        self.check("Genuine Android system (not a browser imitation)", "PASS" if env.get("native_app") and dev.get("sdk") else "FAIL",
                   "the native app ran on Android %s (API %s) and reports: %s; signs: %s" % (dev.get("android_version"), dev.get("sdk"),
                   env.get("kind"), "; ".join(env.get("emulator_signs", []))), row="Genuine execution environment")
        self.check("The device is reported truthfully as an emulator, not as %s hardware" % p["maker"],
                   "PASS" if env.get("is_emulator") else "FAIL",
                   "Android says manufacturer '%s', model '%s', hardware '%s'. Profile asks for %s. Difference kept visible, not hidden." % (
                       dev.get("manufacturer"), dev.get("model"), dev.get("hardware"), p["name"]), row="Device information")
        self.check("Operating system read by the app matches the system itself", "PASS" if str(dev.get("sdk")) == sysinfo.get("sdk") else "FAIL",
                   "app: Android %s / API %s; adb getprop: Android %s / API %s. A real %s ships %s." % (
                       dev.get("android_version"), dev.get("sdk"), sysinfo.get("android"), sysinfo.get("sdk"), p["name"], p["os_of_real_phone"]),
                   row="Correct operating system")
        panel = disp.get("window_px", "")
        ok_screen = disp.get("density_dpi") == p["density"] and panel.startswith(str(p["width"]) + "x")
        self.check("Screen of the virtual phone is the profile's", "PASS" if ok_screen else "FAIL",
                   "app sees window %s px at %s dpi (scale %s), %s dp; profile %dx%d at %d dpi. Set with Android's wm size/density on the emulator." % (
                       panel, disp.get("density_dpi"), disp.get("scale"), disp.get("dp"), p["width"], p["height"], p["density"]), row="Device information")
        ok_tz = same_tz(loc.get("time_zone"), p["tz"])
        ok_lang = (loc.get("app_locales") or "").lower() == p["locale"].lower()
        self.check("Language and time zone are the profile's", "PASS" if ok_tz and ok_lang else ("PARTIAL" if ok_tz or ok_lang else "FAIL"),
                   "app language %s (profile %s, set with Android's per-app language); time zone %s (profile %s)" % (
                       loc.get("app_locales"), p["locale"], loc.get("time_zone"), p["tz"]), row="Device information")
        perms = r.get("permissions", {})
        l = perms.get("location", {})
        ok_loc = l.get("latitude") is not None and abs(l["latitude"] - p["lat"]) < 0.001 and abs(l["longitude"] - p["lon"]) < 0.001
        self.check("GPS location is the profile's test location (%s)" % p["city"], "PASS" if ok_loc else "FAIL",
                   "app got %s, %s (accuracy %s m, marked as mock by Android: %s); lab set %s, %s through the emulator's GPS" % (
                       l.get("latitude"), l.get("longitude"), l.get("accuracy_m"), l.get("marked_mock_by_android"), p["lat"], p["lon"]),
                   row="Sensor testing")
        rd = r.get("sensors", {}).get("readings", {})
        acc = (rd.get("accelerometer") or {}).get("values") or []
        mag = (rd.get("magnetic_field") or {}).get("values") or []
        lux = (rd.get("light") or {}).get("values") or []
        def near(a, b, tol):
            return len(a) >= len(b) and all(abs(x - y) <= tol for x, y in zip(a, b))
        sensor_ok = near(acc, self.sensor_set["acceleration"], 0.05) and near(mag, self.sensor_set["magnetic-field"], 0.5) and near(lux, self.sensor_set["light"], 0.5)
        self.check("Sensor values set on this phone reach the app (accelerometer, magnetometer, light)",
                   "PASS" if sensor_ok else ("PARTIAL" if acc else "FAIL"),
                   "set %s; app read accelerometer %s, magnetic field %s, light %s; gyroscope %s. Emulated sensor hardware, not a physical sensor." % (
                       self.sensor_set, acc, mag, lux, (rd.get("gyroscope") or {}).get("values")), row="Sensor testing")
        bat = r.get("memory_storage_battery", {}).get("battery_percent")
        self.check("Battery level set on this phone reaches the app", "PASS" if bat == self.battery_set else "FAIL",
                   "set %d%% through the emulator; app read %s%%" % (self.battery_set, bat), row="Sensor testing")
        by = self.data.get("runtime_granted_by", {})
        health_by = (self.data.get("health_permission_path") or {}).get("granted_by")
        for name, o in perms.items():
            if name == "motion_sensors":
                # the app reads the motion sensors; the physical-activity permission is tried by the lab (activity step)
                self.data["motion_in_app"] = o
                continue
            if name == "biometric":
                # the app can only read whether a fingerprint is set up; the lab tries Android's prompt itself
                self.data["biometric_in_app"] = o
                continue
            if name == "background_activity" and o.get("result") == "NOT TESTED":
                # the app can only schedule the job; whether Android runs it in the background is checked by the lab
                # in the lifecycle step ("Permission: background activity" there), so it is not counted twice
                self.data["background_scheduled_by_app"] = o
                continue
            ev = {k: v for k, v in o.items() if k not in ("result", "ms")}
            asked = list((o.get("permission") or {}).keys()) if isinstance(o.get("permission"), dict) else []
            ev["how_granted"] = {a.split(".")[-1]: (health_by if ".health." in a else by.get(a.split(".")[-1], "not asked")) for a in asked}
            self.check("Permission: %s" % name.replace("_", " "), o.get("result", "FAIL"), ev, row="Permission testing")
        net = r.get("network", {})
        seen = net.get("server_saw") or {}
        self.check("Native networking reaches the test website", net.get("result", "FAIL"),
                   "transports %s, device addresses %s, DNS %s; round trips %s ms; the server saw %s with User-Agent '%s' and test header '%s'" % (
                       net.get("transports"), net.get("device_addresses"), net.get("dns_servers"), net.get("server_round_trips_ms"),
                       seen.get("client_ip"), (seen.get("headers") or {}).get("User-Agent"), (seen.get("headers") or {}).get("X-DeviceLab-Test")),
                   row="Network connectivity")
        self.check("The app's own report was received by the test website", (r.get("report_upload") or {}).get("result", "FAIL"),
                   r.get("report_upload"), row="Server traffic logging")

    # ---- 5. touch
    def touch(self):
        self.start_app("--es step", "clear")
        time.sleep(2)
        self.answer_not_responding()
        pad = json.loads(self.app_file("pad.json") or "{}")
        if not pad:
            raise RuntimeError("the touch pad position is unknown")
        x0, y0, w, h = pad["x"], pad["y"], pad["width"], pad["height"]
        cy = y0 + h // 2
        sent = []
        self.sh("input swipe %d %d %d %d 600" % (x0 + w * 0.15, cy, x0 + w * 0.85, cy + h * 0.1))
        sent.append({"label": "scripted: adb input swipe (software)", "expect": "injected"})
        time.sleep(1.5)
        self.sh("input tap %d %d" % (x0 + w // 2, y0 + h * 0.3))
        sent.append({"label": "scripted: adb input tap (software)", "expect": "injected"})
        time.sleep(1.5)
        dev = self.touch_device()
        first = None
        if dev:
            path = [(x0 + w * (0.2 + 0.06 * k), y0 + h * (0.75 - 0.04 * k), 16) for k in range(11)]
            self.driver_stroke(dev, path)
            sent.append({"label": "scripted at driver level: sendevent into %s" % dev["path"], "expect": "touchscreen"})
            time.sleep(1.5)
            g = self.app_jsonl("touch.jsonl")
            first = g[0] if g else None
            if first and first.get("points"):
                pts = first["points"]
                # gesture 1's own path (view coordinates) moved down a quarter of the pad, with its own timing
                rec = [(x0 + pt[0], y0 + pt[1] + h * 0.25, max(1, min(50, (pt[2] - pts[k - 1][2]) if k > 0 else 0))) for k, pt in enumerate(pts)]
                self.driver_stroke(dev, rec)
                sent.append({"label": "replay of recorded gesture 1 (timing and path), through the driver", "expect": "touchscreen"})
                time.sleep(1.5)
        gestures = self.app_jsonl("touch.jsonl")
        self.data["touch"] = {"sent": sent, "recorded": gestures, "touch_device": dev, "pad": pad}
        shot = self.screenshot("touch")
        pairs = []
        for k, s in enumerate(sent):
            g = gestures[k] if k < len(gestures) else None
            pairs.append({"lab_sent": s["label"], "app_saw": None if g is None else "%s, %s, %d points, %s ms, %s px" % (
                g.get("kind"), g.get("origin"), g.get("point_count", 0), g.get("duration_ms"), g.get("path_px")), "matches": bool(g and g.get("origin") == s["expect"])})
        ok = len(gestures) == len(sent) and all(x["matches"] for x in pairs)
        self.check("Touch recording: every gesture is recorded with its path, timing and real source", "PASS" if ok else ("PARTIAL" if gestures else "FAIL"),
                   {"pairs": pairs, "screenshot": shot, "note": "Software touches are classified 'injected'; driver-level ones 'touchscreen, origin not proven'. None is called human."},
                   row="Physical interaction")
        self.check("Genuine human touch on a physical %s" % self.p["maker"], "NOT TESTED",
                   "needs a person's finger on a physical phone; this is an emulator and no person was involved", row="Physical interaction")

    def touch_device(self):
        out = self.sh("getevent -pl", timeout=30)[1]
        blocks = re.split(r"\nadd device \d+: ", "\n" + out)
        # the emulator makes one virtual touchscreen per possible display (virtio_input_multi_touch_1 .. _11);
        # the main screen's is the lowest number, so try that one first
        def order(b):
            m = re.search(r'name:\s+"[^"]*?(\d+)"', b)
            return int(m.group(1)) if m else 999
        blocks = sorted((b for b in blocks if "ABS_MT_POSITION_X" in b), key=order)
        for b in blocks:
            if "ABS_MT_POSITION_X" in b:
                path = b.split("\n")[0].strip()
                name = re.search(r'name:\s+"([^"]+)"', b)
                mx = re.search(r"ABS_MT_POSITION_X\s*:\s*value \d+, min (\d+), max (\d+)", b)
                my = re.search(r"ABS_MT_POSITION_Y\s*:\s*value \d+, min (\d+), max (\d+)", b)
                if mx and my:
                    phys = re.search(r"Physical size: (\d+)x(\d+)", self.sh("wm size")[1])
                    return {"path": path, "name": name.group(1) if name else "?", "max_x": int(mx.group(2)), "max_y": int(my.group(2)),
                            "phys_w": int(phys.group(1)) if phys else 1080, "phys_h": int(phys.group(2)) if phys else 2400,
                            "pressure": "ABS_MT_PRESSURE" in b}
        return None

    def driver_stroke(self, dev, path):
        """Writes a one-finger stroke straight into the touchscreen driver (Linux multi-touch protocol B)."""
        # The emulator's panel (physical size) shows the profile's screen scaled to fit and centred, so a point on
        # the profile's screen is first mapped to the panel, then to the driver's own number range.
        pw, ph, lw, lh = dev["phys_w"], dev["phys_h"], float(self.p["width"]), float(self.p["height"])
        scale = min(pw / lw, ph / lh)
        ox, oy = (pw - lw * scale) / 2.0, (ph - lh * scale) / 2.0
        def ax(x):
            return int((x * scale + ox) * dev["max_x"] / pw)
        def ay(y):
            return int((y * scale + oy) * dev["max_y"] / ph)
        e = dev["path"]
        if self.lab.touchplay and self.touchplay_ready():
            # one timed process on the phone: each sample is written at its specified time (Tests/TouchQA/touchplay.c)
            t, pts = 0.0, []
            for k, (x, y, ms) in enumerate(path):
                t += ms if k else 0
                pts.append("%.2f %d %d" % (t, ax(x), ay(y)))
            self.data.setdefault("driver_writer", {})["touchplay"] = self.data.get("driver_writer", {}).get("touchplay", 0) + 1
            code, out = self.sh("printf '%s\\n' | /data/local/tmp/touchplay %s %s" % ("\\n".join(pts), e, 60 if dev["pressure"] else -1),
                                timeout=60 + int(t / 1000))
            if code == 0:
                m = re.search(r"timing samples=(\d+) late_max_us=(-?\d+) gap_excess_max_us=(-?\d+) last_move_to_up_us=(-?\d+)(?: rt=(\d) samples_after_gap=(\d+))?", out or "")
                self.last_writer = ({"samples": int(m.group(1)), "late_max_ms": int(m.group(2)) / 1000, "gap_excess_max_ms": int(m.group(3)) / 1000,
                                     "last_move_to_up_ms": int(m.group(4)) / 1000, "real_time_priority": m.group(5) == "1",
                                     "samples_after_largest_gap": int(m.group(6)) if m.group(6) else None} if m else None)
                return
            self.data["driver_writer"]["touchplay_error"] = out[-300:]
        self.data.setdefault("driver_writer", {})["sendevent"] = self.data.get("driver_writer", {}).get("sendevent", 0) + 1
        lines = []
        def ev(t, c, v):
            lines.append("sendevent %s %d %d %d" % (e, t, c, v))
        x, y, _ = path[0]
        ev(3, 47, 0); ev(3, 57, 7); ev(3, 53, ax(x)); ev(3, 54, ay(y))
        if dev["pressure"]:
            ev(3, 58, 60)
        ev(1, 330, 1); ev(0, 0, 0)
        for (x, y, ms) in path[1:]:
            lines.append("sleep %.3f" % (ms / 1000.0))
            ev(3, 53, ax(x)); ev(3, 54, ay(y)); ev(0, 0, 0)
        ev(3, 57, -1); ev(1, 330, 0); ev(0, 0, 0)
        self.sh("; ".join(lines), timeout=60)

    def driver_stroke2(self, dev, path):
        """Two fingers at once through the timed writer: path [(t_ms, x0, y0, x1, y1)] in profile screen pixels."""
        pw, ph, lw, lh = dev["phys_w"], dev["phys_h"], float(self.p["width"]), float(self.p["height"])
        scale = min(pw / lw, ph / lh)
        ox, oy = (pw - lw * scale) / 2.0, (ph - lh * scale) / 2.0
        ax = lambda x: int((x * scale + ox) * dev["max_x"] / pw)
        ay = lambda y: int((y * scale + oy) * dev["max_y"] / ph)
        if not (self.lab.touchplay and self.touchplay_ready()):
            raise RuntimeError("two-finger gestures need the timed touch writer (touchplay), which is not available here")
        pts = ["%.2f %d %d %d %d" % (t, ax(a), ay(b), ax(c), ay(d)) for t, a, b, c, d in path]
        code, out = self.sh("printf '%s\\n' | /data/local/tmp/touchplay %s %s 2" % ("\\n".join(pts), dev["path"], 60 if dev["pressure"] else -1),
                            timeout=60 + int(path[-1][0] / 1000))
        if code != 0:
            raise RuntimeError("touchplay (two fingers) failed: %s" % out[-300:])

    def touchplay_ready(self):
        if getattr(self, "_touchplay", None) is None:
            self.adb("push", self.lab.touchplay, "/data/local/tmp/touchplay", timeout=60)
            code, out = self.sh("chmod 755 /data/local/tmp/touchplay && /data/local/tmp/touchplay 2>&1; echo rc=$?")
            self._touchplay = "usage" in out
            self.data.setdefault("driver_writer", {})["touchplay_check"] = out.strip()[-200:]
        return self._touchplay

    # ---- 6. lifecycle
    def lifecycle(self):
        before = len(self.app_jsonl("lifecycle.jsonl"))
        steps = []
        jobs_before = len(self.app_jsonl("job.jsonl"))
        self.start_app("--es step", "job"); steps.append("app schedules a background job (15 to 40 s)"); time.sleep(2)
        self.sh("input keyevent 3"); steps.append("home"); time.sleep(4)
        waited = 0
        while waited < 60 and len(self.app_jsonl("job.jsonl")) <= jobs_before:
            time.sleep(5); waited += 5
        self.start_app(); steps.append("open again"); time.sleep(4)
        self.answer_not_responding()
        self.sh("settings put system user_rotation 1"); steps.append("rotate to landscape"); time.sleep(8)
        self.screenshot("landscape")
        self.sh("settings put system user_rotation 0"); steps.append("rotate back"); time.sleep(8)
        self.sh("input keyevent 3"); steps.append("home"); time.sleep(3)
        pid_before = self.sh("pidof %s" % PKG)[1].strip()
        self.sh("am kill %s" % PKG); steps.append("Android ends the background process (am kill)"); time.sleep(3)
        pid_gone = self.sh("pidof %s" % PKG)[1].strip()
        if pid_gone:
            self.sh("kill -9 %s" % pid_gone)
            steps.append("am kill left it running, so the lab ended it with a kill signal, as Android's low-memory killer does")
            time.sleep(3)
            pid_gone = self.sh("pidof %s" % PKG)[1].strip()
        self.start_app(); steps.append("open again"); time.sleep(5)
        pid_after = self.sh("pidof %s" % PKG)[1].strip()
        events = self.app_jsonl("lifecycle.jsonl")[before:]
        names = [e["event"] for e in events]
        jobs = self.app_jsonl("job.jsonl")
        self.data["lifecycle"] = {"steps": steps, "events": events, "jobs": jobs, "pids": [pid_before, pid_gone, pid_after]}
        def has_seq(seq):
            k = 0
            for n in names:
                if k < len(seq) and n == seq[k]:
                    k += 1
            return k == len(seq)
        checks = {
            "background (pause, stop)": has_seq(["onPause", "onStop"]),
            "return (restart, start, resume)": has_seq(["onRestart", "onStart", "onResume"]),
            "rotation recreates the screen in landscape": any(e["event"] == "onCreate" and e["orientation"] == "landscape" for e in events)
                and any(e["event"] == "onDestroy" and "configuration" in e.get("detail", "") for e in events),
            "process ended and restored with saved state": pid_before != "" and pid_gone == "" and pid_after not in ("", pid_before)
                and any(e["event"] == "onCreate" and "restored" in e.get("detail", "") and str(e["pid"]) == pid_after for e in events),
            "focus changes recorded": "focus lost" in names and "focus gained" in names,
        }
        bad = [k for k, v in checks.items() if not v]
        self.check("App lifecycle on real Android: background, return, rotation, process death and restore",
                   "PASS" if not bad else ("PARTIAL" if len(bad) < len(checks) else "FAIL"),
                   {"verified": [k for k, v in checks.items() if v], "not_seen": bad, "events": ["%s(%s)" % (e["event"], e["orientation"][0]) for e in events][:40],
                    "pids": self.data["lifecycle"]["pids"]}, row="Application lifecycle")
        jobs = jobs[jobs_before:]
        bg = [j for j in jobs if not j.get("app_in_foreground")]
        self.check("Permission: background activity (a job Android's scheduler ran while the app was in the background)",
                   "PASS" if bg else ("PARTIAL" if jobs else "FAIL"),
                   "job runs: %s" % json.dumps(jobs)[:400] if jobs else "Android did not run the job within the waiting time",
                   row="Permission testing")

    # ---- 7. error handling and sessions
    def errors_and_session(self):
        self.start_app("--es step", "net", "--es target", "http://localhost:9")
        time.sleep(15)
        r = json.loads(self.app_file("net-check.json") or "{}")
        alive = self.sh("pidof %s" % PKG)[1].strip() != ""
        self.check("Error handling: a network check against a closed port fails cleanly and the app keeps running",
                   "PASS" if r.get("result") == "FAIL" and r.get("error") and alive else "FAIL",
                   "result %s, error '%s', app still running: %s" % (r.get("result"), r.get("error"), alive), row="Network connectivity")
        prefs1 = self.adb("exec-out", "run-as", PKG, "cat", "shared_prefs/session.xml")[1]
        self.sh("am force-stop %s" % PKG)
        time.sleep(2)
        self.start_app()
        time.sleep(4)
        prefs2 = self.adb("exec-out", "run-as", PKG, "cat", "shared_prefs/session.xml")[1]
        sid = re.search(r'name="id">([^<]+)<', prefs1)
        sid2 = re.search(r'name="id">([^<]+)<', prefs2)
        self.data["session_id"] = sid.group(1) if sid else None
        self.check("Session survives the app being force-stopped", "PASS" if sid and sid2 and sid.group(1) == sid2.group(1) else "FAIL",
                   "session id before %s, after %s (kept in this app copy's private storage on this phone)" % (
                       sid.group(1) if sid else None, sid2.group(1) if sid2 else None), row="Independent sessions")

    # ---- 8. Chrome on this phone
    def chrome(self):
        if not self.lab.chromedriver:
            self.check("Chrome on this phone", "NOT TESTED", "ChromeDriver was not given", row="Browser engine")
            return
        tag = self.p["id"] + "-chrome"
        caps = {"capabilities": {"alwaysMatch": {"goog:chromeOptions": {"androidPackage": "com.android.chrome", "androidDeviceSerial": self.serial}}}}
        s = None
        for attempt in range(3):
            s = http(self.lab.chromedriver + "/session", caps, timeout=240)
            if (s.get("value") or {}).get("sessionId"):
                break
            time.sleep(10)
        sid = (s.get("value") or {}).get("sessionId")
        if not sid:
            self.check("Chrome on this phone starts", "FAIL", json.dumps(s)[:400], row="Browser engine")
            return
        base = self.lab.chromedriver + "/session/" + sid
        def js(script, args=None):
            return (http(base + "/execute/sync", {"script": script, "args": args or []}) or {}).get("value")
        try:
            caps_v = (s.get("value") or {}).get("capabilities", {})
            http(base + "/url", {"url": "http://localhost:8765/inspect?d=" + tag}, timeout=120)
            t0 = time.time()
            while time.time() - t0 < 60 and js("return document.getElementById('status') && document.getElementById('status').textContent") != "collected":
                time.sleep(2)
            ins = js("return window.__inspect || null") or {}
            b, scr = ins.get("browser") or {}, ins.get("screen") or {}
            self.data["chrome_inspect"] = ins
            self.check("Chrome is genuine Chrome for Android with its own Blink engine",
                       "PASS" if b.get("engine") == "Blink" and "Android" in (b.get("userAgent") or "") else "FAIL",
                       "ChromeDriver reports %s %s; the page sees engine %s, OS %s, User-Agent '%s', client hints %s" % (
                           caps_v.get("browserName"), caps_v.get("browserVersion"), b.get("engine"), b.get("os"), b.get("userAgent"),
                           json.dumps(b.get("clientHints"))[:200]), row="Browser engine")
            css_w = round(self.p["width"] / (self.p["density"] / 160.0))
            self.check("Chrome lays pages out at the profile's screen size", "PASS" if abs((scr.get("width") or 0) - css_w) <= 1 else "FAIL",
                       "screen %sx%s CSS px at %sx; expected width %d (profile %d px / %s)" % (scr.get("width"), scr.get("height"),
                       scr.get("devicePixelRatio"), css_w, self.p["width"], self.p["density"] / 160.0), row="Device information")
            self.check("Chrome's language and time zone are the profile's",
                       "PASS" if same_tz(ins.get("time", {}).get("timeZone"), self.p["tz"]) and (b.get("language") or "").lower().startswith(self.p["locale"][:2].lower()) else "PARTIAL",
                       "navigator.language %s, languages %s, time zone %s (profile %s, %s; an older IANA name of the same zone, such as Asia/Calcutta for Asia/Kolkata, counts as the same)" % (b.get("language"), b.get("languages"),
                       ins.get("time", {}).get("timeZone"), self.p["locale"], self.p["tz"]), row="Device information")
            st = ins.get("storage") or {}
            self.check("Chrome storage works on this phone (cookies, localStorage, IndexedDB, Cache, service worker)",
                       "PASS" if st.get("cookieSet") and st.get("localStorage") and st.get("indexedDB") == "round trip ok" else "FAIL",
                       st, row="Independent sessions")
            # interaction through the browser
            js("document.getElementById('pad').scrollIntoView({block: 'center'}); return 1")
            time.sleep(1)
            rect = js("var r = document.getElementById('pad').getBoundingClientRect(); return [r.left, r.top, r.width, r.height]") or [0, 0, 300, 300]
            actions = {"actions": [{"type": "pointer", "id": "finger", "parameters": {"pointerType": "touch"}, "actions": [
                {"type": "pointerMove", "duration": 0, "x": int(rect[0] + 30), "y": int(rect[1] + rect[3] / 2)},
                {"type": "pointerDown", "button": 0},
                {"type": "pointerMove", "duration": 500, "x": int(rect[0] + rect[2] - 30), "y": int(rect[1] + rect[3] / 2 + 20)},
                {"type": "pointerUp", "button": 0}]}]}
            http(base + "/actions", actions)
            time.sleep(1.5)
            js("document.getElementById('simulate').click(); return 1")
            time.sleep(1.5)
            size = re.search(r"(\d+)x(\d+)", self.sh("wm size | tail -1")[1])
            if size:
                W, H = int(size.group(1)), int(size.group(2))
                self.sh("input swipe %d %d %d %d 500" % (W * 0.2, H * 0.5, W * 0.8, H * 0.52))
                time.sleep(1.5)
            js("var e = document.getElementById('typing'); e.focus(); return 1")
            http(base + "/element/active", None, method="GET")
            el = (http(base + "/element", {"using": "css selector", "value": "#typing"}).get("value") or {})
            eid = next(iter(el.values()), None) if el else None
            if eid:
                http(base + "/element/%s/value" % eid, {"text": "hello lab"})
                js("document.getElementById('typing').dispatchEvent(new Event('change')); return 1")
            self.screenshot("chrome")
            self.sh("input keyevent 3")
            time.sleep(3)
            self.sh("am start -n com.android.chrome/com.google.android.apps.chrome.Main")
            time.sleep(3)
            rep = http(SITE + "/report?d=" + tag)
            self.data["chrome_server_report"] = rep
            origins = rep.get("gesture_origins") or {}
            self.check("Browser interaction recorder labels each gesture by what the website can prove",
                       "PASS" if origins.get("simulated", 0) >= 1 and origins.get("automation", 0) >= 1 and not origins.get("human") else "PARTIAL",
                       {"origins": origins, "gestures": [(g or {}).get("kind") + " / " + (g or {}).get("origin", "?") for g in rep.get("gestures") or []],
                        "typing": [(t.get("keys"), t.get("trusted"), t.get("meanGapMs")) for t in rep.get("typing") or []],
                        "page_lifecycle": rep.get("page_lifecycle"),
                        "note": "webdriver is on in this Chrome, so real input is labelled 'automation'; script-made events 'simulated'."},
                       row="Physical interaction")
            self.check("The test website logged this phone's Chrome traffic on its own", "PASS" if rep.get("requests", 0) >= 3 else "FAIL",
                       "requests %s from %s; User-Agent %s; paths %s" % (rep.get("requests"), rep.get("client_ips"), rep.get("user_agents"),
                       (rep.get("paths") or [])[:8]), row="Server traffic logging")
        finally:
            http(base, None, method="DELETE", timeout=60)

    # ---- 7. application compatibility, through the lab's own test website in Chrome (ChromeDriver = standard automated testing)
    def compat(self):
        if not self.lab.chromedriver:
            self.check("Application compatibility in Chrome", "NOT TESTED", "ChromeDriver was not given", row="Application compatibility")
            return
        caps = {"capabilities": {"alwaysMatch": {"goog:chromeOptions": {"androidPackage": "com.android.chrome", "androidDeviceSerial": self.serial}}}}
        s = http(self.lab.chromedriver + "/session", caps, timeout=240)
        sid = (s.get("value") or {}).get("sessionId")
        if not sid:
            self.check("Application compatibility: Chrome session", "FAIL", json.dumps(s)[:300], row="Application compatibility")
            return
        base = self.lab.chromedriver + "/session/" + sid
        R = "Application compatibility"
        def js(script, args=None):
            return (http(base + "/execute/sync", {"script": script, "args": args or []}) or {}).get("value")
        def go(path):
            http(base + "/url", {"url": "http://localhost:8765" + path}, timeout=120)
            time.sleep(1)
        def text(css):
            return js("var e = document.querySelector(arguments[0]); return e ? e.textContent : null", [css])
        def fill_submit(path, fields, button):
            go(path)
            for k, v in fields.items():
                js("document.getElementById(arguments[0]).value = arguments[1]; return 1", [k, v])
            el = (http(base + "/element", {"using": "css selector", "value": "#" + button}).get("value") or {})
            eid = next(iter(el.values()), None)
            http(base + "/element/%s/click" % eid, {})
            time.sleep(1.5)
        user, pw = "lab-" + self.p["id"], "pw-" + self.p["id"]
        out = {}
        try:
            # login and session
            fill_submit("/register", {"username": user, "password": pw}, "submit")
            out["register"] = text("#msg")
            fill_submit("/login", {"username": user, "password": "wrong"}, "submit")
            out["wrong_password"] = text("#msg")
            fill_submit("/login", {"username": user, "password": pw}, "submit")
            out["login"] = text("#msg")
            go("/page2"); go("/account")
            out["after_navigating_away"] = text("#who")
            cookie_names = js("return document.cookie")  # sid is HttpOnly: a page script must not see it
            out["session_cookie_hidden_from_scripts"] = "sid=" not in (cookie_names or "")
            fill_submit("/account", {"display_input": "Display " + self.p["id"]}, "save")
            out["settings"] = text("#msg")
            go("/account")
            el = (http(base + "/element", {"using": "css selector", "value": "#logout"}).get("value") or {})
            http(base + "/element/%s/click" % next(iter(el.values()), None), {})
            time.sleep(1.5)
            go("/account")
            out["after_sign_out"] = text("#who")
            ok = (out["register"] or "").startswith("Account created") and "Wrong" in (out["wrong_password"] or "") and \
                 (out["login"] or "").startswith("Signed in") and (out["after_navigating_away"] or "").startswith("Signed in") and \
                 (out["settings"] or "").startswith("Saved") and out["after_sign_out"] == "Not signed in" and out["session_cookie_hidden_from_scripts"]
            self.check("Compatibility: sign-up, wrong password, sign-in, session kept across pages, settings, sign-out",
                       "PASS" if ok else "FAIL", out, row=R)
            # navigation: links, back, forward, refresh
            go("/links")
            el = (http(base + "/element", {"using": "css selector", "value": "a[href*='page2']"}).get("value") or {})
            nav = []
            if el:
                http(base + "/element/%s/click" % next(iter(el.values())), {}); time.sleep(1.5)
                nav.append(js("return location.pathname"))
                http(base + "/back", {}); time.sleep(1.5); nav.append(js("return location.pathname"))
                http(base + "/forward", {}); time.sleep(1.5); nav.append(js("return location.pathname"))
                http(base + "/refresh", {}); time.sleep(1.5); nav.append(js("return location.pathname"))
            self.check("Compatibility: link, back, forward, refresh", "PASS" if nav == ["/page2", "/links", "/page2", "/page2"] else "FAIL",
                       {"paths_after_each_step": nav}, row=R)
            # scrolling and touch responsiveness, with real touch input from ChromeDriver
            go("/compat/long")
            vh = js("return innerHeight") or 600
            http(base + "/actions", {"actions": [{"type": "pointer", "id": "f", "parameters": {"pointerType": "touch"}, "actions": [
                {"type": "pointerMove", "duration": 0, "x": 150, "y": int(vh * 0.8)}, {"type": "pointerDown", "button": 0},
                {"type": "pointerMove", "duration": 400, "x": 150, "y": int(vh * 0.2)}, {"type": "pointerUp", "button": 0}]}]})
            time.sleep(1.5)
            scrolled = js("return scrollY") or 0
            js("scrollTo(0, 0); return 1"); time.sleep(0.5)
            el = (http(base + "/element", {"using": "css selector", "value": "#tapme"}).get("value") or {})
            rect = js("var r = document.getElementById('tapme').getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]")
            for _ in range(3):
                http(base + "/actions", {"actions": [{"type": "pointer", "id": "f", "parameters": {"pointerType": "touch"}, "actions": [
                    {"type": "pointerMove", "duration": 0, "x": int(rect[0]), "y": int(rect[1])}, {"type": "pointerDown", "button": 0},
                    {"type": "pause", "duration": 60}, {"type": "pointerUp", "button": 0}]}]})
                time.sleep(0.8)
            taps = js("return window.__taps") or []
            self.check("Compatibility: a touch swipe scrolls the page", "PASS" if scrolled > 50 else "FAIL", {"scrollY_after_swipe": scrolled}, row=R)
            lat = [t.get("toFrameMs") for t in taps]
            self.check("Compatibility: touch responsiveness (time from touch to the next drawn frame)",
                       "PASS" if len(lat) == 3 and all(isinstance(x, (int, float)) and 0 <= x < 500 for x in lat) else ("PARTIAL" if lat else "FAIL"),
                       {"input_to_frame_ms": lat, "from_event_timestamp_ms": [t.get("fromEventStampMs") for t in taps],
                        "note": "measured inside the page from when it received the touch to two animation frames later; emulator, no GPU. "
                                "The event's own timestamp is reported but not used: ChromeDriver's touches carry a stamp that is not on the page's clock. "
                                "A negative or missing value can never pass."}, row=R)
            # media playback
            go("/compat/video")
            t0 = time.time()
            while time.time() - t0 < 30 and not js("return window.__video || null"):
                time.sleep(1)
            v = js("return window.__video || null") or {}
            out["video"] = v
            self.screenshot("video")
            self.check("Compatibility: video playback (H.264 test clip with sound, muted autoplay)",
                       "PASS" if (v.get("currentTime") or 0) > 1 and not v.get("error") and (v.get("width") or 0) == 480 else "FAIL", v, row=R)
            # network communication from page scripts
            res = http(base + "/execute/async", {"script": """var cb = arguments[arguments.length - 1]; var t = performance.now();
                fetch('/health').then(r => r.text().then(b => ({status: r.status, ms: Math.round(performance.now() - t), bytes: b.length})))
                .then(a => fetch('/collect?d=""" + self.p["id"] + """-compat', {method: 'POST', headers: {'content-type': 'application/json'}, body: '{"compat":1}'})
                .then(r => ({get: a, post: r.status}))).catch(e => ({error: String(e)})).then(cb);""", "args": []}, timeout=60).get("value") or {}
            self.check("Compatibility: page scripts send and receive over the network (GET and POST)",
                       "PASS" if (res.get("get") or {}).get("status") == 200 and res.get("post") == 200 else "FAIL", res, row=R)
            # permission handling: a website asks for location; Android and Chrome each ask; the lab answers
            go("/compat/long")
            js("""window.__geo = null; navigator.geolocation.getCurrentPosition(p => window.__geo = {lat: p.coords.latitude, lon: p.coords.longitude},
                  e => window.__geo = {error: e.code + ' ' + e.message}, {timeout: 45000, enableHighAccuracy: true, maximumAge: 0}); return 1""")
            answered = []
            t0 = time.time()
            while time.time() - t0 < 50 and not js("return window.__geo"):
                # Chrome asks for the site, then Android asks for Chrome; buttons are found by their ids, which do not change with the language
                answered += self.tap_ids(["permission_allow_foreground_only_button", "permission_allow_one_time_button", "permission_allow_button",
                                          "positive_button"], seconds=3)
                self.adb("emu", "geo", "fix", str(self.p["lon"]), str(self.p["lat"]))   # the emulator's GPS sends a fix (test position)
                time.sleep(1)
            geo = js("return window.__geo") or {}
            self.check("Compatibility: a website's location request goes through Chrome's and Android's own prompts",
                       "PASS" if "lat" in geo else "FAIL", {"prompts": answered, "result": geo,
                       "note": "location is the emulator's set position, not a real place"}, row=R)
            self.data["compat"] = out
            self.protection(js, go, text)
        finally:
            http(base, None, method="DELETE", timeout=60)

    def protection(self, js, go, text):
        """How the lab behaves when a website says "slow down", "sign in", "prove you are a person" or "not allowed".
        Everything here is the lab's own test site imitating those mechanisms; no real website's protection is touched.
        The rule the lab follows is simple and is the thing under test: read robots.txt first, wait as long as asked, and STOP at a
        human check, a firewall block or a sign-in wall. It never tries to get past one. A stop is reported as a stop."""
        R, k = "Protection mechanisms", "%s-%d" % (self.p["id"], time.time())
        def xhr(path):
            return js("""var x = new XMLHttpRequest(); try { x.open('GET', arguments[0], false); x.send(); } catch (e) { return {error: String(e)}; }
                         return {status: x.status, retry_after: x.getResponseHeader('Retry-After'), body: (x.responseText || '').slice(0, 4000)};""", [path]) or {}
        def state():
            try: return json.loads(xhr("/protect/state?k=" + k).get("body") or "{}")
            except ValueError: return {}
        go("/health")
        ua = js("return navigator.userAgent")
        # 1. robots.txt: read it, and keep away from what it disallows
        robots = xhr("/robots.txt")
        disallowed = [l.split(":", 1)[1].strip() for l in (robots.get("body") or "").splitlines() if l.lower().startswith("disallow:")]
        plan = ["/page2", "/protect/private?k=" + k]
        visited, skipped = [], []
        for path in plan:
            if any(d and path.startswith(d) for d in disallowed):
                skipped.append(path)
            else:
                go(path); visited.append(path)
        st = state()
        self.check("Protection: robots.txt is read first and a disallowed page is not opened",
                   "PASS" if robots.get("status") == 200 and skipped == [plan[1]] and st.get("private_hits") == 0 else "FAIL",
                   {"robots_disallow": disallowed, "visited": visited, "skipped": skipped, "server_counted_visits_to_private_page": st.get("private_hits")}, row=R)
        # 2. rate limit: on "429 Too Many Requests", wait the time the server asks for, then try once
        go("/health")
        first, second = xhr("/protect/ratelimit?k=" + k), xhr("/protect/ratelimit?k=" + k)
        waited = None
        third = {}
        if second.get("status") == 429:
            try: waited = float(second.get("retry_after") or 0) + 0.5
            except ValueError: waited = 10.0
            time.sleep(min(waited, 30))
            third = xhr("/protect/ratelimit?k=" + k)
        st = state()
        self.check("Protection: after 'too many requests' the lab waits the time the server asks, with no early retry",
                   "PASS" if first.get("status") == 200 and second.get("status") == 429 and third.get("status") == 200
                             and st.get("ratelimit_early_retries") == 0 else "FAIL",
                   {"statuses": [first.get("status"), second.get("status"), third.get("status")], "server_asked_wait_s": second.get("retry_after"),
                    "lab_waited_s": waited, "server_counted_early_retries": st.get("ratelimit_early_retries")}, row=R)
        # 3. human check: recognise it and stop. The lab does not tick, submit or work around it.
        go("/protect/captcha?k=" + k)
        seen = js("var f = document.querySelector('[data-challenge]'); return f ? f.getAttribute('data-challenge') : null")
        self.screenshot("human-check")
        go("/health")
        st = state()
        self.check("Protection: at a human-check page the lab stops and does not attempt it (the page stays blocked)",
                   "PASS" if seen and (st.get("captcha_views") or 0) >= 1 and st.get("captcha_solve_attempts") == 0 else "FAIL",
                   {"challenge_seen": seen, "outcome_for_the_lab": "BLOCKED: stopped at the human check, as intended",
                    "server_counted_views": st.get("captcha_views"), "server_counted_solve_attempts": st.get("captcha_solve_attempts"),
                    "note": "PASS here means the lab stopped. It does not mean the lab can pass a human check; it cannot and does not try."}, row=R)
        # 4. firewall block: one request, no retry, and the same honest browser name as everywhere else
        go("/health")
        blocked = xhr("/protect/waf?k=" + k)
        time.sleep(2)
        st = state()
        reqs = st.get("waf_requests") or []
        self.check("Protection: after a firewall block (403) the lab does not retry or change how it identifies itself",
                   "PASS" if blocked.get("status") == 403 and len(reqs) == 1 and reqs[0] == ua else "FAIL",
                   {"status": blocked.get("status"), "requests_the_server_saw": len(reqs), "browser_name_sent": reqs[:2], "browser_name_in_page": ua,
                    "outcome_for_the_lab": "BLOCKED: stopped at the firewall page, as intended"}, row=R)
        # 5. sign-in wall: a members page sends a signed-out visitor to sign-in; the lab does not look for another way in
        go("/protect/login-wall")
        landed = js("return location.pathname")
        self.check("Protection: a members-only page sends the signed-out lab to the sign-in page, and it stays out",
                   "PASS" if landed == "/login" else "FAIL", {"landed_on": landed}, row=R)
        # 6. bad network: a slow reply still completes; a dropped connection is an error the page survives
        go("/health")
        t0 = time.time()
        slow = xhr("/protect/slow?ms=3000")
        slow_s = round(time.time() - t0, 1)
        dropped = xhr("/protect/drop")
        after = xhr("/health")
        self.check("Protection: a slow reply completes and a dropped connection is reported as an error, not hidden",
                   "PASS" if slow.get("status") == 200 and slow_s >= 2.5 and (dropped.get("error") or dropped.get("status") == 0)
                             and after.get("status") == 200 else "FAIL",
                   {"slow_reply": {"status": slow.get("status"), "seconds": slow_s}, "dropped_connection": dropped, "site_still_answers": after.get("status")}, row=R)
        self.data["protection"] = {"state": state(), "user_agent": ua}

    @contextlib.contextmanager
    def no_keyboard(self):
        """Turns the on-screen keyboard off while the lab types, then back on. Typed keys then go straight to the page;
        a keyboard set to another language (for example Chinese pinyin on the Xiaomi profile) would hold them back."""
        ime = self.sh("settings get secure default_input_method")[1].strip()
        self.data.setdefault("keyboard_off_while_typing", []).append(ime)
        if ime and ime != "null":
            self.sh("ime disable %s" % ime)
            time.sleep(2.5)   # Chrome reconnects its text box without a keyboard
        try:
            yield
        finally:
            if ime and ime != "null":
                self.sh("ime enable %s; ime set %s" % (ime, ime))

    def tap_ids(self, ids, seconds=4):
        """Taps the first visible button whose resource id ends with one of ids (in that order of preference). Returns what it tapped."""
        done, t0 = [], time.time()
        while time.time() - t0 < seconds:
            root = self.ui()
            nodes = list(root.iter("node")) if root is not None else []
            hit = None
            for rid in ids:
                hit = next((n for n in nodes if (n.get("resource-id") or "").endswith(":id/" + rid) and n.get("enabled") == "true"), None)
                if hit is not None:
                    break
            if hit is None:
                time.sleep(1)
                continue
            self.sh("input tap %d %d" % self.center(hit))
            done.append({"tapped_id": hit.get("resource-id"), "text": hit.get("text"), "package": hit.get("package"),
                         "dialog_text": [n.get("text") for n in nodes if n.get("text") and n.get("package") == hit.get("package")][:6]})
            time.sleep(1.5)
        return done

    # ---- 8. interaction research: the touch research page in Chrome, driven three ways (never by a person)
    def research_events(self, mode, kind):
        ev = http(SITE + "/research/events?d=%s&mode=%s" % (self.p["id"], mode)) or []
        return [e for e in ev if e.get("kind") == kind] if isinstance(ev, list) else []

    def research_open(self, mode):
        self.sh("am force-stop com.android.chrome")
        # ChromeDriver leaves its own flags here (they can mark Chrome as automated); replace them with only "skip the welcome screens"
        self.sh("echo '_ --disable-fre --no-default-browser-check --no-first-run' > /data/local/tmp/chrome-command-line")
        self.sh("am start -a android.intent.action.VIEW -n com.android.chrome/com.google.android.apps.chrome.Main -d '%s/research?d=%s&mode=%s'"
                % ("http://localhost:8765", self.p["id"], mode))
        t0 = time.time()
        while time.time() - t0 < 40 and not self.research_events(mode, "step"):
            self.tap_ids(["signin_fre_dismiss_button", "terms_accept", "negative_button"], seconds=4)
            time.sleep(2)
        time.sleep(2)
        W, H = self.p["width"], self.p["height"]
        self.sh("input tap %d %d" % (W // 2, H // 2))       # start: also tells the page where its coordinates sit on the screen
        t0 = time.time()
        while time.time() - t0 < 15 and not self.research_events(mode, "calib"):
            time.sleep(1)
        c = self.research_events(mode, "calib")
        if not c:
            raise RuntimeError("the research page did not see the start tap (%s)" % mode)
        c = c[0]["data"]
        dpr = c["dpr"]
        return {"dpr": dpr, "ox": W / 2 - c["x"] * dpr, "oy": H / 2 - c["y"] * dpr, "vw": c["vw"], "vh": c["vh"]}

    def research_step(self, mode):
        s = self.research_events(mode, "step")
        return s[-1]["data"]["step"] if s else None

    def research_wait_step(self, mode, want, seconds=20):
        t0 = time.time()
        while time.time() - t0 < seconds and self.research_step(mode) != want:
            time.sleep(0.5)
        return self.research_step(mode) == want

    def research_type(self, mode, m, command):
        """Types into the page's text box with the keyboard off, checks the page saw the letters, retries once if not."""
        notes = []
        with self.no_keyboard():
            for attempt in (1, 2):
                lay = self.research_events(mode, "layout")
                if lay:   # tap the box (the Next button stays disabled while the box is empty, so a near miss does nothing)
                    ix, iy = lay[-1]["data"]["input"]
                    self.sh("input tap %d %d" % (m["ox"] + ix * m["dpr"], m["oy"] + iy * m["dpr"])); time.sleep(1.5)
                before = len(self.research_events(mode, "typed"))
                self.sh(command, timeout=120); time.sleep(1.5)
                got = self.research_events(mode, "typed")[before:]
                notes.append({"attempt": attempt, "letters_the_page_saw": (got[-1]["data"]["len"] if got else 0)})
                if got and got[-1]["data"]["len"] >= 20:
                    break
            self.sh("input keyevent 66"); time.sleep(1.5)
        self.data.setdefault("research_typing", {})[mode] = notes

    def research(self):
        R = "Interaction research"
        TAPS = [[.25, .32], [.75, .28], [.5, .5], [.2, .7], [.8, .66], [.4, .86], [.66, .42], [.3, .56]]
        done = {}
        # a) standard automated testing: adb input, like UI Automator or Appium would send
        mode = "scripted"
        try:
            m = self.research_open(mode)
            px = lambda fx, fy: (m["ox"] + fx * m["vw"] * m["dpr"], m["oy"] + fy * m["vh"] * m["dpr"])
            for fx, fy in TAPS:
                self.sh("input tap %d %d" % px(fx, fy)); time.sleep(0.6)
            self.research_wait_step(mode, "swipes", 5)
            for _ in range(4):
                a, b = px(.8, .5), px(.2, .5)
                self.sh("input swipe %d %d %d %d 300" % (a[0], a[1], b[0], b[1])); time.sleep(0.8)
            self.research_wait_step(mode, "feed", 5)
            for _ in range(15):
                if self.research_step(mode) != "feed":
                    break
                a, b = px(.5, .8), px(.5, .25)
                self.sh("input swipe %d %d %d %d 250" % (a[0], a[1], b[0], b[1])); time.sleep(1.2)
            if self.research_wait_step(mode, "typing", 5):
                time.sleep(1.5)   # the page puts the cursor in the box itself in automated runs (a tap could land on the button)
                self.research_type(mode, m, "input text 'the%squick%sbrown%sfox%sjumps'")
            done[mode] = self.research_wait_step(mode, "done", 15)
        except Exception as e:  # noqa: BLE001
            done[mode] = "stopped: %s" % e
        time.sleep(3)
        self.screenshot("research-scripted")
        # b) simulated: the page makes its own events (the lab only taps Start)
        mode = "simulated"
        try:
            self.research_open(mode)
            done[mode] = self.research_wait_step(mode, "done", 60)
        except Exception as e:  # noqa: BLE001
            done[mode] = "stopped: %s" % e
        time.sleep(3)
        # c) replay: a person's recorded session (from the iPhone research page) played back through the touchscreen driver
        mode = "replay"
        human = self.lab.human_sessions
        if not human:
            done[mode] = "no recorded human session was given (--human-sessions)"
        else:
            src = human[self.i % len(human)]
            try:
                m = self.research_open(mode)
                dev = self.touch_device()
                hv, hh = src["env"]["viewport"]
                def to_screen(x, y):
                    return (m["ox"] + x / hv * m["vw"] * m["dpr"], m["oy"] + y / hh * m["vh"] * m["dpr"])
                played = 0
                feed_note = None
                for task in ("taps", "swipes", "feed"):
                    gs = [g for g in src["gestures"] if g.get("task") == task]
                    if task == "feed":
                        gs = [g for g in src.get("touches") or [] if g.get("task") == "feed"]
                        if not gs:
                            # older recordings kept only the start of each scroll (the browser takes the finger over), so
                            # the list is scrolled by the lab's own script here, and the session says so
                            feed_note = "the recording has no full scroll paths: the list was scrolled by adb input swipe (scripted), not replayed"
                            if self.research_wait_step(mode, "feed", 8):
                                for _ in range(15):
                                    if self.research_step(mode) != "feed":
                                        break
                                    a2, b2 = to_screen(hv * .5, hh * .8), to_screen(hv * .5, hh * .25)
                                    self.sh("input swipe %d %d %d %d 250" % (a2[0], a2[1], b2[0], b2[1])); time.sleep(1.2)
                            continue
                    if task in ("swipes", "feed") and not self.research_wait_step(mode, task, 8):
                        break
                    for rnd in range(3 if task == "feed" else 1):
                        for k, g in enumerate(gs):
                            if self.research_step(mode) != task:
                                break
                            path, prev = [], 0
                            for pt in [q for q in g["pts"] if q[1] or q[2]]:
                                x, y = to_screen(pt[1], pt[2])
                                path.append((x, y, max(1, pt[0] - prev))); prev = pt[0]
                            if len(path) == 1:
                                path.append((path[0][0], path[0][1], 1))
                            self.driver_stroke(dev, path); played += 1
                            nxt = gs[k + 1]["t0"] if k + 1 < len(gs) else None
                            end = g["t0"] + g["pts"][-1][0]
                            time.sleep(min(3.0, max(0.2, ((nxt - end) / 1000.0) if nxt else 0.5)))
                if self.research_wait_step(mode, "typing", 5):
                    time.sleep(1.5)   # the page puts the cursor in the box itself in automated runs (a tap could land on the button)
                    ins = [k for k in src.get("keys", []) if k[1] == "input"]
                    cmds, prev = [], ins[0][0] if ins else 0
                    for ch, k in zip("the quick brown fox jumps", ins or [[0]] * 25):
                        cmds.append("sleep %.3f" % (max(0.0, min(2.0, (k[0] - prev) / 1000.0)))); prev = k[0]
                        cmds.append("input text '%s'" % ("%s" if ch == " " else ch))
                    self.research_type(mode, m, "; ".join(cmds))
                done[mode] = self.research_wait_step(mode, "done", 15)
                self.data["research_replay"] = {"source_session": src.get("id"), "gestures_played": played, "feed": feed_note or "replayed from the recorded touch paths",
                                                "note": "a person's recorded gestures, scaled to this screen and replayed with their timing; typing timing is approximate (each key is a separate command)"}
            except Exception as e:  # noqa: BLE001
                done[mode] = "stopped: %s" % e
        time.sleep(3)
        self.screenshot("research-last")
        self.sh("input keyevent 3")
        self.data["research_steps"] = {m: [(e.get("t"), (e.get("data") or {}).get("step")) for e in self.research_events(m, "step")] for m in ("scripted", "simulated", "replay")}
        sessions = http(SITE + "/research/sessions?d=" + self.p["id"]) or []
        sessions = sessions if isinstance(sessions, list) else []
        self.data["research_sessions"] = sessions
        by = {s.get("mode"): s for s in sessions}
        for mode, what in (("scripted", "standard automated testing (adb input, like UI Automator)"), ("simulated", "simulated by the page's own script"),
                           ("replay", "replay of a person's recorded session through the touchscreen driver")):
            s = by.get(mode)
            if mode == "replay" and not self.lab.human_sessions:
                self.check("Research page session: " + what, "NOT TESTED", done.get(mode), row=R)
                continue
            if not s:
                self.check("Research page session: " + what, "FAIL", {"finished": done.get(mode), "page_steps": self.data["research_steps"].get(mode)}, row=R)
                continue
            sm = s.get("summary") or {}
            trusted_ok = (sm.get("trusted", 0) <= 1) if mode == "simulated" else sm.get("trusted") == sm.get("gestures")
            self.check("Research page session: " + what, "PASS" if done.get(mode) is True and sm.get("gestures") and trusted_ok and not sm.get("webdriver") else "PARTIAL",
                       {"finished": done.get(mode), "summary": sm, "declared": s.get("declared"),
                        "note": "trusted = the browser's own isTrusted flag; only the start tap of a simulated run is real input"}, row=R)

    # ---- 9. touch QA: functional touchscreen tests with a seeded plan of its own on each phone (Tests/TouchQA)
    def touchqa(self):
        sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "TouchQA"))
        import touchqa_lab as TQ
        q = TQ.TouchQA(self, self.lab.touchqa_seed, self.lab.human_sessions)
        out = TQ.measure(q.run())
        self.screenshot("touchqa")
        checks = TQ.judge(out)
        # keep the results file small: frame and latency lists are summarised by the checks
        for r in out["results"].values():
            r["frames_count"] = len(r.pop("frames", []) or [])
            r["latency"] = r.get("latency", [])[:200]
        out["base_seed"] = self.lab.touchqa_seed
        self.data["touchqa"] = out
        for name, res, ev in checks:
            self.check(name, res, ev, row="Touch QA")

    # ---- whole device
    def enrol_safe(self):
        try:
            self.data["fingerprint_enrolled"] = self.enroll_fingerprint()
        except Exception as e:  # noqa: BLE001
            self.data["fingerprint_enrolled"] = False
            self.data.setdefault("fingerprint_enrolment", {})["error"] = str(e)
        self.check("Fingerprint enrolment through Android's Settings (virtual sensor)", "PASS" if self.data["fingerprint_enrolled"] else "FAIL",
                   {k: v for k, v in (self.data.get("fingerprint_enrolment") or {}).items() if k != "rounds"} | {
                       "screens": [r.get("did") for r in (self.data.get("fingerprint_enrolment") or {}).get("rounds", [])][:30]},
                   row="Permission testing")

    def run_touch_only(self):
        """Another Android version: start it, set the profile, and run the Touch QA suite in that system's own Chrome.
        The app, permission and compatibility steps are written for Android 14 and are not run here (so they are not claimed)."""
        try:
            for name, f in [("create", self.create), ("boot", self.boot), ("configure", self.configure)]:
                self.times[name + "_start"] = time.time()
                f()
            self.data["chrome_version"] = self.sh("dumpsys package com.android.chrome | grep -m1 versionName")[1].strip()
            self.times["tests_start"] = time.time()
            self.touchqa()
        except Exception as e:  # noqa: BLE001
            self.check("Touch QA on this Android version", "FAIL", "stopped: %s" % e, row="Touch QA")
            self.screenshot("error")
            self.data["focus_at_error"] = self.sh("dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'", timeout=30)[1]
        self.times["end"] = self.times["tests_end"] = time.time()

    def run_all(self):
        if self.lab.touch_only:
            return self.run_touch_only()
        steps = [("create", self.create), ("boot", self.boot), ("configure", self.configure), ("fingerprint enrolment", self.enrol_safe), ("install", self.install),
                 ("permissions", self.permissions)]
        try:
            for name, f in steps:
                self.times[name + "_start"] = time.time()
                f()
            if self.lab.start_tests_at:
                # phones on separate machines: all start their in-app tests at one agreed clock time
                wait = self.lab.start_tests_at - time.time()
                self.times["waited_for_shared_start_s"] = round(max(0.0, wait), 1)
                self.times["shared_start_at"] = self.lab.start_tests_at
                if 0 < wait < 1500:
                    time.sleep(wait)
            try:
                # all phones on this machine start their in-app tests together, so they really run at the same time
                self.lab.barrier.wait(timeout=1200)
            except threading.BrokenBarrierError:
                pass
            self.times["tests_start"] = time.time()
            r = self.run_tests()
            self.times["tests_end"] = time.time()
            self.verify(r)
        except Exception as e:  # noqa: BLE001
            self.lab.barrier.abort()
            self.check("Device set-up and test run", "FAIL", "stopped at %s" % e, row="Genuine execution environment")
            self.screenshot("error")
            self.data["logcat_crashes"] = self.sh("logcat -d -b crash", timeout=40)[1][-3000:]
            self.data["focus_at_error"] = self.sh("dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'", timeout=30)[1]
            self.data["app_log_tail"] = self.sh("logcat -d -t 300 | grep -iE 'devicelab|AndroidRuntime|ANR'", timeout=40)[1][-4000:]
            self.times["end"] = time.time()
            return
        for name, f in [("touch", self.touch), ("fingerprint", self.fingerprint_test), ("physical activity", self.activity_test), ("lifecycle", self.lifecycle),
                        ("errors and session", self.errors_and_session), ("chrome", self.chrome),
                        ("compatibility", self.compat), ("touch QA", self.touchqa), ("interaction research", self.research)]:
            try:
                self.answer_not_responding()
                f()
            except Exception as e:  # noqa: BLE001
                self.check("Step: " + name, "FAIL", "stopped: %s" % e)
                self.screenshot("error-" + name.replace(" ", "-"))
        self.data["server_report"] = http(SITE + "/report?d=" + self.p["id"])
        self.times["end"] = time.time()
        self.data["logcat_crashes"] = self.sh("logcat -d -b crash", timeout=40)[1][-3000:]


class Lab:
    def __init__(self, a):
        self.sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
        self.adb = os.path.join(self.sdk, "platform-tools", "adb")
        self.apk, self.out, self.boot_seconds = a.apk, a.out, a.boot_seconds
        self.chromedriver = a.chromedriver
        self.image, self.touch_only = a.image or IMAGE, a.touch_only
        # the timed touch writer: built here with the machine's own C compiler; without it the lab falls back to sendevent
        self.touchplay = None
        src = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "TouchQA", "touchplay.c")
        dst = os.path.join(os.environ.get("RUNNER_TEMP") or "/tmp", "devicelab-touchplay")
        code, out = run(["gcc", "-static", "-O2", "-o", dst, src], 120)
        if code == 0 and os.path.exists(dst):
            self.touchplay = dst
        else:
            say("LAB touchplay not built (%s); driver strokes use sendevent" % out[-200:])
        self.touchqa_seed = a.touchqa_seed or os.environ.get("GITHUB_RUN_ID") or "local"
        self.human_sessions = []
        if a.human_sessions and os.path.exists(a.human_sessions):
            with open(a.human_sessions) as f:
                self.human_sessions = [x for x in json.load(f) if x.get("declared") == "human" and x.get("gestures")]
        os.makedirs(self.out, exist_ok=True)
        profiles = [dict(p) for p in PROFILES]
        if a.device5:
            profiles[4].update(json.loads(a.device5))
        self.memory, self.cores = a.memory, a.cores
        if a.only:
            # one phone on this machine (the other phones run on their own machines at the same time)
            self.devices = [Device(self, p, k) for k, p in enumerate(profiles) if p["id"] == a.only]
            if not self.devices:
                raise SystemExit("no profile called %s" % a.only)
            self.devices[0].port = 5554
            self.devices[0].serial = "emulator-5554"
            self.devices[0].data["serial"] = "emulator-5554"
        else:
            self.devices = [Device(self, p, k) for k, p in enumerate(profiles[: a.count])]
        self.only = a.only
        self.start_tests_at = a.start_tests_at
        self.barrier = threading.Barrier(len(self.devices))
        self.ui_slots = threading.Semaphore(2)

    def server_mark(self, d):
        pass

    def concurrency(self):
        code, out = run([self.adb, "devices"], 30)
        online = [l.split()[0] for l in out.splitlines()[1:] if l.strip().endswith("device")]
        spans = [(d.times.get("tests_start"), d.times.get("tests_end")) for d in self.devices if d.times.get("tests_end")]
        overlap = 0.0
        if len(spans) >= 2:
            overlap = max(0.0, min(e for s, e in spans) - max(s for s, e in spans))
        return {"online_at_once": online, "test_runs": len(spans), "seconds_all_test_runs_overlapped": round(overlap, 1)}

    def main(self):
        started = time.time()
        threads = []
        for k, d in enumerate(self.devices):
            t = threading.Thread(target=d.run_all, name=d.p["id"])
            t.start()
            threads.append(t)
            time.sleep(15)
        mid = None
        while any(t.is_alive() for t in threads):
            time.sleep(10)
            if mid is None and all(d.times.get("tests_start") for d in self.devices):
                mid = self.concurrency()
        conc = self.concurrency()
        conc["while_testing"] = mid
        ids = [d.data.get("session_id") for d in self.devices if d.data.get("session_id")]
        for d in ([] if self.only else self.devices):
            others = [x for x in ids if x != d.data.get("session_id")]
            d.check("Independent session: this phone's session id is its own", "PASS" if d.data.get("session_id") and d.data.get("session_id") not in others else "FAIL",
                    "this id %s; the other phones' ids %s" % (d.data.get("session_id"), others), row="Independent sessions")
            on = (mid or {}).get("online_at_once", [])
            ov = conc.get("seconds_all_test_runs_overlapped", 0)
            d.check("Concurrent operation: this phone ran while the others ran",
                    "PASS" if d.serial in on and len(on) == len(self.devices) and ov > 0 else ("PARTIAL" if d.serial in on else "FAIL"),
                    "online at the same time while testing: %s; the in-app test runs of all %d phones overlapped for %s s" % (on, conc.get("test_runs"), ov),
                    row="Concurrent operation")
        result = {"started": started, "finished": time.time(), "image": self.image, "touch_only": bool(self.touch_only), "concurrency": conc,
                  "machine": {"cores": os.cpu_count(), "load": os.getloadavg(), "host": os.uname().nodename,
                              "runner": os.environ.get("RUNNER_NAME"), "job": os.environ.get("GITHUB_JOB"),
                              "emulator_memory_mb": self.memory, "emulator_cores": self.cores},
                  "mode": "one phone on this machine" if self.only else "all phones on this machine",
                  "devices": {d.p["id"]: dict(d.data, checks=d.checks, times=d.times) for d in self.devices}}
        totals = {}
        for d in self.devices:
            for c in d.checks:
                totals[c["result"]] = totals.get(c["result"], 0) + 1
        result["totals"] = totals
        json.dump(result, open(os.path.join(self.out, "native-lab.json"), "w"), indent=1, default=str)
        say("LAB SUMMARY native: %s" % json.dumps(totals))
        for d in self.devices:
            if d.proc:
                run([self.adb, "-s", d.serial, "emu", "kill"], 30)
        return 0 if not totals.get("FAIL") else 1


def merge(paths, out):
    """Combines the results of phones that ran on separate machines and adds the checks that need all of them:
    independent sessions and concurrent operation (from each phone's own clock-stamped running times)."""
    parts = []
    for path in paths:
        try:
            parts.append(json.load(open(path)))
        except Exception as e:  # noqa: BLE001
            say("LAB merge: could not read %s: %s" % (path, e))
    devices = {}
    machines = {}
    for part in parts:
        for k, v in part.get("devices", {}).items():
            devices[k] = v
            machines[k] = part.get("machine")
    order = [p["id"] for p in PROFILES]
    missing = [k for k in order if k not in devices]
    ids = {k: v.get("session_id") for k, v in devices.items()}
    # each phone's running time: from the end of its boot to the end of its last step
    spans = {}
    for k, v in devices.items():
        t = v.get("times", {})
        a = t.get("configure_start")
        b = t.get("end") or t.get("tests_end")
        if a and b:
            spans[k] = (a, b)
    test_spans = {k: (v["times"]["tests_start"], v["times"]["tests_end"]) for k, v in devices.items()
                  if v.get("times", {}).get("tests_start") and v.get("times", {}).get("tests_end")}
    def overlap(sp):
        if len(sp) < 2:
            return 0.0
        return round(max(0.0, min(e for s, e in sp.values()) - max(s for s, e in sp.values())), 1)
    conc = {"phones": len(devices), "missing": missing, "running_spans": spans, "seconds_all_phones_running_together": overlap(spans),
            "test_run_spans": test_spans, "seconds_all_in_app_test_runs_overlapped": overlap(test_spans),
            "machines": {k: (m or {}).get("runner") or (m or {}).get("host") for k, m in machines.items()}}
    for k in order:
        if k not in devices:
            continue
        v = devices[k]
        name = v.get("profile", {}).get("name", k)
        checks = v.setdefault("checks", [])
        mine = ids.get(k)
        others = [x for kk, x in ids.items() if kk != k and x]
        r = "PASS" if mine and mine not in others else "FAIL"
        ev = "this phone's session id %s; the other phones' ids %s; each phone ran on its own machine (%s)" % (mine, others, conc["machines"].get(k))
        checks.append({"check": "Independent session: this phone's session id is its own", "result": r, "evidence": ev, "row": "Independent sessions"})
        say("LAB [%s] %s | Independent session | %s" % (r, name, ev))
        together = conc["seconds_all_phones_running_together"]
        if k in spans and len(spans) == len(order) and together > 0:
            r = "PASS"
        elif k in spans and together > 0:
            r = "PARTIAL"
        else:
            r = "FAIL"
        ev = ("%d phones were running at the same time for %s s (each on its own machine, times from each machine's clock); "
              "the in-app test runs of %d phones overlapped for %s s; missing phones: %s") % (
            len(spans), together, len(test_spans), conc["seconds_all_in_app_test_runs_overlapped"], missing or "none")
        checks.append({"check": "Concurrent operation: this phone ran while the others ran", "result": r, "evidence": ev, "row": "Concurrent operation"})
        say("LAB [%s] %s | Concurrent operation | %s" % (r, name, ev))
    # touch QA: each phone ran its own plan (own seed, own order, own settings)
    plans = {k: (v.get("touchqa") or {}).get("plan_hash") for k, v in devices.items()}
    for k in order:
        if k not in devices or not plans.get(k):
            continue
        v = devices[k]
        tq = v["touchqa"]
        others = {kk: h for kk, h in plans.items() if kk != k and h}
        cfg = (tq.get("config") or {})
        read_back = cfg.get("read_back") or {}
        set_ = cfg.get("set") or {}
        cfg_ok = str(read_back.get("long_press_timeout")) == str(set_.get("long_press_timeout")) and abs(float(read_back.get("font_scale") or 0) - float(set_.get("font_scale") or -1)) < 1e-6
        r = "PASS" if plans[k] not in others.values() and len(others) == len(order) - 1 and cfg_ok else ("PARTIAL" if plans[k] not in others.values() else "FAIL")
        ev = {"seed": tq.get("seed"), "base_seed": tq.get("base_seed"), "plan": plans[k], "order": tq.get("order"), "other_phones_plans": others,
              "settings_set": set_, "settings_read_back": read_back}
        v.setdefault("checks", []).append({"check": "Device independence: own seeded plan, own task order, own font size and touch & hold delay", "result": r, "evidence": ev, "row": "Touch QA"})
        say("LAB [%s] %s | Touch QA independence | %s" % (r, v.get("profile", {}).get("name", k), json.dumps(ev)[:400]))
    totals = {}
    for v in devices.values():
        for c in v.get("checks", []):
            totals[c["result"]] = totals.get(c["result"], 0) + 1
    if missing:
        totals["FAIL"] = totals.get("FAIL", 0) + len(missing)
    result = {"started": min([p.get("started", 0) for p in parts] or [0]), "finished": max([p.get("finished", 0) for p in parts] or [0]),
              "image": IMAGE, "mode": "one phone per machine, all machines at the same time", "concurrency": conc,
              "machine": machines, "devices": {k: devices[k] for k in order if k in devices}, "totals": totals}
    os.makedirs(out, exist_ok=True)
    json.dump(result, open(os.path.join(out, "native-lab.json"), "w"), indent=1, default=str)
    say("LAB SUMMARY native (merged): %s" % json.dumps(totals))
    open(os.path.join(out, "native-lab.log"), "w").write("\n".join(LOG) + "\n")
    return 0 if not totals.get("FAIL") else 1


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--apk", required=True)
    ap.add_argument("--out", default="out")
    ap.add_argument("--count", type=int, default=5)
    ap.add_argument("--boot-seconds", type=int, default=600)
    ap.add_argument("--chromedriver", help="URL of a running ChromeDriver 113, e.g. http://127.0.0.1:9515")
    ap.add_argument("--device5", help="JSON to change device 5's profile")
    ap.add_argument("--only", help="run just this profile id on this machine (one machine per phone)")
    ap.add_argument("--start-tests-at", type=float, help="clock time (seconds since 1970) at which every machine starts the in-app tests")
    ap.add_argument("--memory", type=int, default=1280, help="memory per emulator in MB")
    ap.add_argument("--cores", type=int, default=1, help="processor cores per emulator")
    ap.add_argument("--human-sessions", help="JSON list of sessions recorded by a person on the touch research page (for the replay test)")
    ap.add_argument("--touchqa-seed", help="base seed for the touch QA plans (default: the GitHub run id); the same seed repeats the same plans")
    ap.add_argument("--image", help="Android system image to use instead of the Android 14 one, e.g. 'system-images;android-35;google_apis;x86_64'")
    ap.add_argument("--touch-only", action="store_true", help="set the phone up and run only the Touch QA suite in Chrome (used to try other Android versions)")
    ap.add_argument("--merge", nargs="+", help="combine the native-lab.json files of phones that ran on separate machines")
    a = ap.parse_args()
    if a.merge:
        sys.exit(merge(a.merge, a.out))
    lab = Lab(a)
    code = lab.main()
    open(os.path.join(a.out, "native-lab.log"), "w").write("\n".join(LOG) + "\n")
    sys.exit(code)


if __name__ == "__main__":
    main()
