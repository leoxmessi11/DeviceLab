## Which test runs these files come from

| Files | Test run | Machine |
|---|---|---|
| `qa-report.json`, `detection-report.json`, `genuine/lab-safari-mac.json`, `genuine/lab-safari-simulator.json`, `genuine/lab-safari-proxy-mac.json`, `genuine/lab-safari-proxy-simulator.json`, `genuine/lab-simulator-bridge.json`, `genuine/app-tests-mac.txt`, `genuine/bridge-tests-mac.txt` | GitHub run 48921043720 (12 December 2026), finished with success, with the repository secret `ANTHROPIC_API_KEY` set. App tests: 26 of 26 test groups ran (the identity test included), 0 failures; the live Claude API test passed again (7 PASS). Safari through the recording proxy: 14 PASS, 2 PARTLY on the Mac and on the simulator. Bridge tests: 59 of 59. | GitHub cloud Mac, Xcode, iOS Simulator (Safari 26.2), Safari 27.2 |
| `genuine/lab-desktop.json`, `genuine/lab-android.json`, `genuine/lab-phone.json`, `genuine/phone-screen-touch.png` | GitHub run 48921043744 (12 December 2026), job "android", finished with success | GitHub Linux machine, 4 processor cores, 16 GB memory; Google's Android Emulator, Android 14 |
| `genuine/lab-fleet.json`, `genuine/bridge-tests-linux.txt`, `genuine/fleet-D2..D5-layout.png`, `genuine/fleet-D2-screen.png` | GitHub run 48921043744, job "fleet", finished with success. Bridge tests: 59 of 59. | Same kind of Linux machine |

History of the several-emulators test, nothing left out:

1. Run 48863589429 (machine with 2 cores, 7.7 GB): 2 emulators ran together, the bridge refused a third for lack of
   memory. 2 FAIL: Chrome started on only one emulator.
2. Run 48888051578 (4 cores, 16 GB): 4 emulators ran together. 1 FAIL: Chrome started on two of four. Cause: a
   timing bug in `Host/devicelab_bridge.py` (a request was passed to the Chrome driver before the driver was ready).
   Fixed in two places, with a bridge test that fails without the fix.
3. Run 48889874925: Chrome started on all four. 3 FAIL: on one emulator Android showed "System UI isn't responding"
   and closed Chrome's page, because four emulators filled the machine. The test now waits 45 seconds after the
   emulators start, and if a first page still does not load it starts that one browser session again, once, and
   reports that as PARTLY ("Every browser kept working from its first start").
4. Run 48891731117: 14 PASS, 0 FAIL, and no browser needed a second start.

One check from the phone test ("Android's not-responding message was answered with Wait") appears only in runs where
Android shows that message; it did not in this run, so the phone test has 17 checks instead of 18.

The Mac run 48900187672 had 1 FAIL: typing on the iOS Simulator through Apple's XCUITest timed out after 60
seconds, because XCUITest itself waited a minute for Safari to become idle before typing. The app and the bridge
now allow a touch command up to four minutes. Run 48904216746: the same check passed (18 PASS, 0 FAIL).
The Linux run with the same code, 48904214710, also finished with success.


History of the work of 12 December (device identity, Safari proxy, profile screens on emulators), nothing left out:

1. Run 48911550389 (Mac): 25 of 25 app tests passed, but the new identity test (test 25) was not among them: the
   test project did not list its file. The Safari proxy check failed once on the Mac and once on the simulator:
   a request to a name that does not exist was not in the proxy's list after 2.5 s.
2. Run 48915296426 (Linux): the four-phone check expected Chrome on the emulator to report a coarse pointer and
   failed: it reports "fine" (touch events work, 5 touch points). That check now records the real value as PARTLY.
3. Run 48915456892 (Mac): 26 of 26 app tests ran and passed (identity test: 23 of 23). The proxy check still failed;
   its new diagnostic line showed no proxy record at all: port 9 is on the browsers' list of unsafe ports, so
   Safari never sent the request. Changed to port 59999.
4. Run 48918335152 (Mac): the proxy check passed (14 PASS, 2 PARTLY, both machines). One app check, "Open a new
   tab", failed once (it had passed in run 48915456892 with the same app code). Its evidence was made more
   detailed; the check itself was not changed.
5. Run 48921043720 (Mac) and 48921043744 (Linux): everything passed; "Open a new tab" passed (new tab at /page3,
   loaded, in front). These are the saved results.
6. Run 48949406438 (Mac): the line for the live Claude test said "no key" although the key was set; it now points to
   the group that really tests the key. Test 2 timed out once loading a page (30 s); not changed.
7. Run 48952050836 (Linux): the bridge failed to start when its random key began with "-". Keys are now passed as
   `--key=...`. The fleet check then failed once: after a virtual phone restarted, ChromeDriver said
   "Device emulator-5560 is already in use". The bridge now waits and tries again (up to 4 times); 2 new bridge
   tests (61 in all). Mac run 48952050788 finished with success.
8. Run 48954927297 (Mac): success. Run 48954927273 (Linux), first attempt: the fleet job passed (the restarted
   phone came back after 65 s and a new session worked), but the "android" job had 1 FAIL: Chrome on phone D5
   lost its DevTools connection while loading the test page ("disconnected: not connected to DevTools"). Nothing
   in that part of the code had changed. The same job, run again (attempt 2), passed: 63 PASS, 4 BLOCKED, 0 FAIL;
   phone 20 PASS; desktop 61 PASS. We count this as a one-time failure of Chrome on the emulator, not as fixed.
