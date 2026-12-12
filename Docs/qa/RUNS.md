## Which test runs these files come from

| Files | Test run | Machine |
|---|---|---|
| `qa-report.json`, `genuine/lab-safari-mac.json`, `genuine/lab-safari-simulator.json`, `genuine/lab-simulator-bridge.json`, `genuine/app-tests-mac.txt`, `genuine/bridge-tests-mac.txt` | GitHub run 48904216746 (12 December 2026), finished with success, with the repository secret `ANTHROPIC_API_KEY` set (the live Claude API test first passed in run 48897264510 and again with a new key in 48900187672). App tests: 25 test groups, 0 failures; the live Claude API test ran against the real service for the first time (7 PASS). | GitHub cloud Mac, Xcode, iOS Simulator (Safari 26.2), Safari 27.2 |
| `genuine/lab-desktop.json`, `genuine/lab-android.json`, `genuine/lab-phone.json` | GitHub run 48891731117 (11 December 2026), job "android", finished with success | GitHub Linux machine, 4 processor cores, 16 GB memory; Google's Android Emulator, Android 14 |
| `genuine/lab-fleet.json`, `genuine/bridge-tests-linux.txt`, `genuine/fleet-D2..D5-browser.png` | GitHub run 48891731117, job "fleet", finished with success. Bridge tests: 49 of 49. | Same kind of Linux machine |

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

