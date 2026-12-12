# QA results (made from the saved result files)

This page is written by `Tests/Report/make_report.py` from the files in `Docs/qa/`. Nobody edits it by hand.

## What the five results mean

| Result | Meaning |
|---|---|
| PASS | Verified successfully using real evidence. |
| PARTLY | Some of it works, but limitations remain. |
| BLOCKED | Cannot currently be executed or verified. |
| FAIL | The test ran and the expected result was not achieved. |
| NOT TESTED | No actual test was performed. |

## Totals

| Result | Count |
|---|---|
| PASS | 797 |
| PARTLY | 23 |
| BLOCKED | 25 |
| FAIL | 0 |
| NOT TESTED | 3 |
| all | 848 |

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

## By result file

| File | PASS | PARTLY | BLOCKED | FAIL | NOT TESTED |
|---|---|---|---|---|---|
| `genuine/lab-android.json` | 63 | 0 | 4 | 0 | 0 |
| `genuine/lab-desktop.json` | 61 | 0 | 0 | 0 | 0 |
| `genuine/lab-fleet.json` | 17 | 1 | 1 | 0 | 1 |
| `genuine/lab-phone.json` | 20 | 0 | 0 | 0 | 0 |
| `genuine/lab-safari-mac.json` | 36 | 4 | 5 | 0 | 0 |
| `genuine/lab-safari-proxy-mac.json` | 14 | 2 | 0 | 0 | 0 |
| `genuine/lab-safari-proxy-simulator.json` | 14 | 2 | 0 | 0 | 0 |
| `genuine/lab-safari-simulator.json` | 38 | 4 | 4 | 0 | 0 |
| `genuine/lab-simulator-bridge.json` | 18 | 0 | 2 | 0 | 1 |
| `qa-report.json` | 516 | 10 | 9 | 0 | 1 |

Of the 797 PASS results, 80 were confirmed by something other than the tested program (the test website's own record). The rest were read from the app, browser or device under test.

## FAIL (0)

None.

## BLOCKED (25)

### Android Chrome D2: Genuine Samsung Galaxy S25 Ultra hardware

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | android check on Android 14 (API 34), device model sdk_gphone64_x86_64, Chrome versionName=113.0.5672.136 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | The Android system and Chrome were genuine, but they ran on Google's Android Emulator (a virtual phone), not on a physical Samsung Galaxy S25 Ultra. That needs the handset itself or a real-device service. |
| Where the evidence is | lab-android.json and .log on the results branch (`genuine/lab-android.json`) |
| Limitations | The Android system and Chrome were genuine, but they ran on Google's Android Emulator (a virtual phone), not on a physical Samsung Galaxy S25 Ultra. That needs the handset itself or a real-device service. |
| Independently verified | no: read from the browser or device under test |

### Android Chrome D3: Genuine vivo X200 Pro hardware

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | android check on Android 14 (API 34), device model sdk_gphone64_x86_64, Chrome versionName=113.0.5672.136 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | The Android system and Chrome were genuine, but they ran on Google's Android Emulator (a virtual phone), not on a physical vivo X200 Pro. That needs the handset itself or a real-device service. |
| Where the evidence is | lab-android.json and .log on the results branch (`genuine/lab-android.json`) |
| Limitations | The Android system and Chrome were genuine, but they ran on Google's Android Emulator (a virtual phone), not on a physical vivo X200 Pro. That needs the handset itself or a real-device service. |
| Independently verified | no: read from the browser or device under test |

### Android Chrome D4: Genuine Google Pixel 9 Pro hardware

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | android check on Android 14 (API 34), device model sdk_gphone64_x86_64, Chrome versionName=113.0.5672.136 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | The Android system and Chrome were genuine, but they ran on Google's Android Emulator (a virtual phone), not on a physical Google Pixel 9 Pro. That needs the handset itself or a real-device service. |
| Where the evidence is | lab-android.json and .log on the results branch (`genuine/lab-android.json`) |
| Limitations | The Android system and Chrome were genuine, but they ran on Google's Android Emulator (a virtual phone), not on a physical Google Pixel 9 Pro. That needs the handset itself or a real-device service. |
| Independently verified | no: read from the browser or device under test |

### Android Chrome D5: Genuine Xiaomi 15 Ultra hardware

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | android check on Android 14 (API 34), device model sdk_gphone64_x86_64, Chrome versionName=113.0.5672.136 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | The Android system and Chrome were genuine, but they ran on Google's Android Emulator (a virtual phone), not on a physical Xiaomi 15 Ultra. That needs the handset itself or a real-device service. |
| Where the evidence is | lab-android.json and .log on the results branch (`genuine/lab-android.json`) |
| Limitations | The Android system and Chrome were genuine, but they ran on Google's Android Emulator (a virtual phone), not on a physical Xiaomi 15 Ultra. That needs the handset itself or a real-device service. |
| Independently verified | no: read from the browser or device under test |

### Several Android systems at the same time: These are physical handsets

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () |
| How it was tested | The app's own bridge client and real-browser code, through Host/devicelab_bridge.py with real adb, emulator and ChromeDriver |
| Evidence | No. Each one is Google's Android Emulator (a genuine Android system on a virtual phone). The bridge reports them as: Android emulator (virtual phone). |
| Where the evidence is | ci-results-fleet: lab-fleet.json, lab-fleet.log, fleet-*-browser.png, fleet-*-screen.png, fleet-*-logcat.txt, bridge.log (`genuine/lab-fleet.json`) |
| Limitations | No. Each one is Google's Android Emulator (a genuine Android system on a virtual phone). The bridge reports them as: Android emulator (virtual phone). |
| Independently verified | yes: the test website's own record of what each system sent |

### Genuine Safari on a Mac D1: The DeviceLab test tag is on the requests

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Safari does not let its driver change the user agent, so the tag cannot be added. Safari itself declares automation (navigator.webdriver is true). Screen and user agent are the real device's or browser's own, not this profile's; Test tag and language: this browser service does not allow changing request headers. The browser still declares automation itself (navigator.webdriver); Time zone: this browser service does not allow setting it; Coordinates: this browser service does not allow setting them |
| Where the evidence is | lab-safari-mac.json and .log on the results branch (`genuine/lab-safari-mac.json`) |
| Limitations | Safari does not let its driver change the user agent, so the tag cannot be added. Safari itself declares automation (navigator.webdriver is true). Screen and user agent are the real device's or browser's own, not this profile's; Test tag and language: this browser service does not allow changing request headers. The browser still declares automation itself (navigator.webdriver); Time zone: this browser service does not allow setting it; Coordinates: this browser service does not allow setting them |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on a Mac D1: Network: status code of the page itself

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Safari's timing list has no status codes (responseStatus is missing), and its event stream sends no network events. The page loaded; its code is not available from this browser. |
| Where the evidence is | lab-safari-mac.json and .log on the results branch (`genuine/lab-safari-mac.json`) |
| Limitations | Safari's timing list has no status codes (responseStatus is missing), and its event stream sends no network events. The page loaded; its code is not available from this browser. |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on a Mac D1: Network: failed requests during the page load

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | During the page load (before the recorder is in place) Safari gave: ssing.png?d=safarimacctl status none failure none. The website itself answered 404 for missing.png. |
| Where the evidence is | lab-safari-mac.json and .log on the results branch (`genuine/lab-safari-mac.json`) |
| Limitations | During the page load (before the recorder is in place) Safari gave: ssing.png?d=safarimacctl status none failure none. The website itself answered 404 for missing.png. |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on a Mac D1: Console: an error written while the page was loading is read from the browser

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Not received. The browser's event stream gives the message, level and time of every console call and uncaught error, also during the page load, but no file, line or stack. The recorder adds file, line, column and stack, but only for messages after it was placed in the page. Lines received: |
| Where the evidence is | lab-safari-mac.json and .log on the results branch (`genuine/lab-safari-mac.json`) |
| Limitations | Not received. The browser's event stream gives the message, level and time of every console call and uncaught error, also during the page load, but no file, line or stack. The recorder adds file, line, column and stack, but only for messages after it was placed in the page. Lines received: |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on a Mac D1: Console: Safari's event stream reports the same errors as the recorder

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Cannot be compared: this Safari's event stream delivered no log event at all (connected, subscription accepted, nothing sent). The four late messages were read by the page recorder. |
| Where the evidence is | lab-safari-mac.json and .log on the results branch (`genuine/lab-safari-mac.json`) |
| Limitations | Cannot be compared: this Safari's event stream delivered no log event at all (connected, subscription accepted, nothing sent). The four late messages were read by the page recorder. |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on the iOS Simulator D1: Genuine iPhone 8 hardware

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Safari and iOS were genuine, but they ran on Apple's iOS Simulator on a Mac (a virtual iPhone), not on a physical iPhone 8. That needs the phone itself, connected to a Mac. |
| Where the evidence is | lab-safari-simulator.json and .log on the results branch (`genuine/lab-safari-simulator.json`) |
| Limitations | Safari and iOS were genuine, but they ran on Apple's iOS Simulator on a Mac (a virtual iPhone), not on a physical iPhone 8. That needs the phone itself, connected to a Mac. |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on the iOS Simulator D1: The DeviceLab test tag is on the requests

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Safari does not let its driver change the user agent, so the tag cannot be added. Safari itself declares automation (navigator.webdriver is true). Screen and user agent are the real device's or browser's own, not this profile's; Test tag and language: this browser service does not allow changing request headers. The browser still declares automation itself (navigator.webdriver); Time zone: this browser service does not allow setting it; Coordinates: this browser service does not allow setting them |
| Where the evidence is | lab-safari-simulator.json and .log on the results branch (`genuine/lab-safari-simulator.json`) |
| Limitations | Safari does not let its driver change the user agent, so the tag cannot be added. Safari itself declares automation (navigator.webdriver is true). Screen and user agent are the real device's or browser's own, not this profile's; Test tag and language: this browser service does not allow changing request headers. The browser still declares automation itself (navigator.webdriver); Time zone: this browser service does not allow setting it; Coordinates: this browser service does not allow setting them |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on the iOS Simulator D1: Network: status code of the page itself

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Safari's timing list has no status codes (responseStatus is missing), and its event stream sends no network events. The page loaded; its code is not available from this browser. |
| Where the evidence is | lab-safari-simulator.json and .log on the results branch (`genuine/lab-safari-simulator.json`) |
| Limitations | Safari's timing list has no status codes (responseStatus is missing), and its event stream sends no network events. The page loaded; its code is not available from this browser. |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on the iOS Simulator D1: Network: failed requests during the page load

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | During the page load (before the recorder is in place) Safari gave: ssing.png?d=safarisimctl status none failure none. The website itself answered 404 for missing.png. |
| Where the evidence is | lab-safari-simulator.json and .log on the results branch (`genuine/lab-safari-simulator.json`) |
| Limitations | During the page load (before the recorder is in place) Safari gave: ssing.png?d=safarisimctl status none failure none. The website itself answered 404 for missing.png. |
| Independently verified | no: read from the browser or device under test |

### iOS Simulator: real finger and keyboard input (Apple XCUITest): The website is told that the visit is automated

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | Apple's iOS Simulator (a virtual iPhone, not a handset) with its own Safari, on a GitHub Mac (macOS 15.8.3) |
| How it was tested | Touch commands sent through the bridge to the XCUITest agent (Host/TouchAgent); no WebDriver session and no script in the page |
| Evidence | No. In this mode there is no WebDriver session, so Safari does not set navigator.webdriver, and Safari does not let the user agent be changed, so the DeviceLab test tag cannot be added either. The mode is therefore for your own websites only; the app asks for the owner check before it is used. |
| Where the evidence is | ci-results: lab-simulator-bridge.json, simulator-touch-before.png, simulator-touch-after.png, bridge-logs-mac/ (`genuine/lab-simulator-bridge.json`) |
| Limitations | No. In this mode there is no WebDriver session, so Safari does not set navigator.webdriver, and Safari does not let the user agent be changed, so the DeviceLab test tag cannot be added either. The mode is therefore for your own websites only; the app asks for the owner check before it is used. |
| Independently verified | yes: the test website's own record of the events it saw (each marked trusted or not by Safari) |

### iOS Simulator: real finger and keyboard input (Apple XCUITest): Native touch while a Safari driver session is open

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | Apple's iOS Simulator (a virtual iPhone, not a handset) with its own Safari, on a GitHub Mac (macOS 15.8.3) |
| How it was tested | Touch commands sent through the bridge to the XCUITest agent (Host/TouchAgent); no WebDriver session and no script in the page |
| Evidence | Not possible on Apple's side: while safaridriver holds the page, Safari ignores real fingers (measured in the probe run: the tap was performed, the page saw nothing). So native touch and driver questions are used one after the other, not together. |
| Where the evidence is | ci-results: lab-simulator-bridge.json, simulator-touch-before.png, simulator-touch-after.png, bridge-logs-mac/ (`genuine/lab-simulator-bridge.json`) |
| Limitations | Not possible on Apple's side: while safaridriver holds the page, Safari ignores real fingers (measured in the probe run: the tap was performed, the page saw nothing). So native touch and driver questions are used one after the other, not together. |
| Independently verified | yes: the test website's own record of the events it saw (each marked trusted or not by Safari) |

### Interactivity: Choosing a file in the iOS file picker

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | WebKit shows the system picker for <input type=file>; it needs a person to choose a file and cannot be automated in this test. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | WebKit shows the system picker for <input type=file>; it needs a person to choose a file and cannot be automated in this test. |
| Independently verified | no: read from the app or browser under test |

### Claude loop: Live natural-language control with the real Claude API

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | The app in Apple's iOS Simulator with a stand-in for the Anthropic API on the test machine (no real key was available) |
| How it was tested | XCTest drives the app's own Claude loop; the stand-in records every request it receives |
| Evidence | No Anthropic API key is available in the test environment. Add your key in the app to run the live commands; the loop, tools and error handling above are tested with a scripted API. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | No Anthropic API key is available in the test environment. Add your key in the app to run the live commands; the loop, tools and error handling above are tested with a scripted API. |
| Independently verified | no: read from the app or browser under test |

### Security: File protection set on app data

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | not reported (the simulator does not always report Data Protection) |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | not reported (the simulator does not always report Data Protection) |
| Independently verified | no: read from the app or browser under test |

### Real engine D1: Genuine Safari on a real iPhone 8 (2x screen)

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator |
| How it was tested | The app's real-browser code over W3C WebDriver against the local test website |
| Evidence | Chrome can show this profile's 2x density to style sheets (checked above), but it is not Safari. A real iPhone 8 needs a physical device or a device service (custom kind); none was available to the test. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | Chrome can show this profile's 2x density to style sheets (checked above), but it is not Safari. A real iPhone 8 needs a physical device or a device service (custom kind); none was available to the test. |
| Independently verified | no: read from the app or browser under test |

### Real engine D2: Genuine Android operating system and hardware

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator |
| How it was tested | The app's real-browser code over W3C WebDriver against the local test website |
| Evidence | This run used real Chrome (chrome 158.0.8127.107 on mac) in phone mode on the test Mac: a genuine Blink engine, not an Android phone. A real Samsung Galaxy S25 Ultra needs your own Android device or a device service (custom kind); none was available to the test. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | This run used real Chrome (chrome 158.0.8127.107 on mac) in phone mode on the test Mac: a genuine Blink engine, not an Android phone. A real Samsung Galaxy S25 Ultra needs your own Android device or a device service (custom kind); none was available to the test. |
| Independently verified | no: read from the app or browser under test |

### Real engine D3: Genuine Android operating system and hardware

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator |
| How it was tested | The app's real-browser code over W3C WebDriver against the local test website |
| Evidence | This run used real Chrome (chrome 158.0.8127.107 on mac) in phone mode on the test Mac: a genuine Blink engine, not an Android phone. A real vivo X200 Pro needs your own Android device or a device service (custom kind); none was available to the test. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | This run used real Chrome (chrome 158.0.8127.107 on mac) in phone mode on the test Mac: a genuine Blink engine, not an Android phone. A real vivo X200 Pro needs your own Android device or a device service (custom kind); none was available to the test. |
| Independently verified | no: read from the app or browser under test |

### Real engine D4: Genuine Android operating system and hardware

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator |
| How it was tested | The app's real-browser code over W3C WebDriver against the local test website |
| Evidence | This run used real Chrome (chrome 158.0.8127.107 on mac) in phone mode on the test Mac: a genuine Blink engine, not an Android phone. A real Google Pixel 9 Pro needs your own Android device or a device service (custom kind); none was available to the test. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | This run used real Chrome (chrome 158.0.8127.107 on mac) in phone mode on the test Mac: a genuine Blink engine, not an Android phone. A real Google Pixel 9 Pro needs your own Android device or a device service (custom kind); none was available to the test. |
| Independently verified | no: read from the app or browser under test |

### Real engine D5: Genuine Android operating system and hardware

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator |
| How it was tested | The app's real-browser code over W3C WebDriver against the local test website |
| Evidence | This run used real Chrome (chrome 158.0.8127.107 on mac) in phone mode on the test Mac: a genuine Blink engine, not an Android phone. A real Xiaomi 15 Ultra needs your own Android device or a device service (custom kind); none was available to the test. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | This run used real Chrome (chrome 158.0.8127.107 on mac) in phone mode on the test Mac: a genuine Blink engine, not an Android phone. A real Xiaomi 15 Ultra needs your own Android device or a device service (custom kind); none was available to the test. |
| Independently verified | no: read from the app or browser under test |

### Five genuine environments: Five physical phones (iPhone 8, Galaxy S25 Ultra, Vivo X200 Pro, Pixel 9 Pro, Xiaomi 15 Ultra)

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | This run used five genuine Chrome browsers on the test Mac, each showing one device's profile. No physical handset was connected to the test machine. Physical-phone traffic needs the phones themselves (or a real-device service) linked in the device settings. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | This run used five genuine Chrome browsers on the test Mac, each showing one device's profile. No physical handset was connected to the test machine. Physical-phone traffic needs the phones themselves (or a real-device service) linked in the device settings. |
| Independently verified | no: read from the app or browser under test |

## PARTLY (23)

### Several Android systems at the same time: The pointer kind a website reads (pointer media query)

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () |
| How it was tested | The app's own bridge client and real-browser code, through Host/devicelab_bridge.py with real adb, emulator and ChromeDriver |
| Evidence | Genuine Chrome on the emulator reports: D2: touch events true, maxTouchPoints 5, hover none true, pointer fine, any-pointer coarse false \| D3: touch events true, maxTouchPoints 5, hover none true, pointer fine, any-pointer coarse false \| D4: touch events true, maxTouchPoints 5, hover none true, pointer fine, any-pointer coarse false \| D5: touch events true, maxTouchPoints 5, hover none true, pointer fine, any-pointer coarse false. A physical phone's touchscreen is normally reported as a coarse pointer; the emulator's input device is not. Websites that choose their layout by (pointer: coarse) may behave differently here than on a handset. Verifying the handset value needs a physical phone. |
| Where the evidence is | ci-results-fleet: lab-fleet.json, lab-fleet.log, fleet-*-browser.png, fleet-*-screen.png, fleet-*-logcat.txt, bridge.log (`genuine/lab-fleet.json`) |
| Limitations | Genuine Chrome on the emulator reports: D2: touch events true, maxTouchPoints 5, hover none true, pointer fine, any-pointer coarse false \| D3: touch events true, maxTouchPoints 5, hover none true, pointer fine, any-pointer coarse false \| D4: touch events true, maxTouchPoints 5, hover none true, pointer fine, any-pointer coarse false \| D5: touch events true, maxTouchPoints 5, hover none true, pointer fine, any-pointer coarse false. A physical phone's touchscreen is normally reported as a coarse pointer; the emulator's input device is not. Websites that choose their layout by (pointer: coarse) may behave differently here than on a handset. Verifying the handset value needs a physical phone. |
| Independently verified | yes: the test website's own record of what each system sent |

### Genuine Safari on a Mac D1: Network: the redirect of the page load

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Shown: /redirect?d=safarimacctl&to=%2Fnet-test%3Fd%3Dsafarimacctl led to /net-test?d=safarimacctl (the address DeviceLab opened, and the browser's count of 1 redirect for this page load). Not shown: the redirect's own status code (302), which Safari does not give. |
| Where the evidence is | lab-safari-mac.json and .log on the results branch (`genuine/lab-safari-mac.json`) |
| Limitations | Shown: /redirect?d=safarimacctl&to=%2Fnet-test%3Fd%3Dsafarimacctl led to /net-test?d=safarimacctl (the address DeviceLab opened, and the browser's count of 1 redirect for this page load). Not shown: the redirect's own status code (302), which Safari does not give. |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on a Mac D1: Network inspection as a whole in this browser

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Real requests of the real Safari session, from two of its own records. Limits: Requests of the page load itself are known from the browser's timing list only: address, type, start, duration and size. Safari leaves the status code and the method out of that list. The status code of the page itself is not given by Safari. Redirects of the page load: Safari gives their number for the same website only, not their addresses or codes. Redirects that pass through another website are not shown at all. Requests the page makes by script (fetch, XMLHttpRequest) after the recorder is in place are complete: method, status, failure, start and end, also while still under way. Images, styles and scripts that fail after the recorder is in place are listed as failed, without the reason (Safari gives the page none). Safari's event stream (WebDriver BiDi) accepts a network subscription and then sends no ne… |
| Where the evidence is | lab-safari-mac.json and .log on the results branch (`genuine/lab-safari-mac.json`) |
| Limitations | Real requests of the real Safari session, from two of its own records. Limits: Requests of the page load itself are known from the browser's timing list only: address, type, start, duration and size. Safari leaves the status code and the method out of that list. The status code of the page itself is not given by Safari. Redirects of the page load: Safari gives their number for the same website only, not their addresses or codes. Redirects that pass through another website are not shown at all. Requests the page makes by script (fetch, XMLHttpRequest) after the recorder is in place are complete: method, status, failure, start and end, also while still under way. Images, styles and scripts that fail after the recorder is in place are listed as failed, without the reason (Safari gives the page none). Safari's event stream (WebDriver BiDi) accepts a network subscription and then sends no ne… |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on a Mac D1: Console: Safari's own event stream is connected and delivers

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | The stream connected and accepted the subscription to log events, but this Safari (Safari 27.2 on macOS) has sent no log event, although the page wrote a console error while loading. Events received: none. Console lines therefore come from the page recorder only. |
| Where the evidence is | lab-safari-mac.json and .log on the results branch (`genuine/lab-safari-mac.json`) |
| Limitations | The stream connected and accepted the subscription to log events, but this Safari (Safari 27.2 on macOS) has sent no log event, although the page wrote a console error while loading. Events received: none. Console lines therefore come from the page recorder only. |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on a Mac D1: Console and page errors as a whole in this browser

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Sources: the browser's own event stream (WebDriver BiDi); a recorder DeviceLab placed in the page after it loaded. Limits: The browser's event stream gives the message, level and time of every console call and uncaught error, also during the page load, but no file, line or stack. The recorder adds file, line, column and stack, but only for messages after it was placed in the page. |
| Where the evidence is | lab-safari-mac.json and .log on the results branch (`genuine/lab-safari-mac.json`) |
| Limitations | Sources: the browser's own event stream (WebDriver BiDi); a recorder DeviceLab placed in the page after it loaded. Limits: The browser's event stream gives the message, level and time of every console call and uncaught error, also during the page load, but no file, line or stack. The recorder adds file, line, column and stack, but only for messages after it was placed in the page. |
| Independently verified | no: read from the browser or device under test |

### Safari on a Mac: network through the bridge's recording proxy: A request to this computer itself (127.0.0.1)

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | Safari on a Mac, genuine Safari under Apple's safaridriver on a GitHub Mac (macOS 15.8.3) |
| How it was tested | The Mac's web proxy setting pointed at the recorder of Host/devicelab_bridge.py (--record-proxy); the app's real-browser code read the records through the bridge with its key |
| Evidence | Safari never sends requests for its own computer through a proxy, so the proxy cannot list them. In this page that was the image at 127.0.0.1:9; listed from: nowhere. |
| Where the evidence is | ci-results: lab-safari-proxy-mac.json and .log, bridge-proxy.log (`genuine/lab-safari-proxy-mac.json`) |
| Limitations | Safari never sends requests for its own computer through a proxy, so the proxy cannot list them. In this page that was the image at 127.0.0.1:9; listed from: nowhere. |
| Independently verified | yes: the test website's own request record |

### Safari on a Mac: network through the bridge's recording proxy: Status codes of encrypted (https) requests

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | Safari on a Mac, genuine Safari under Apple's safaridriver on a GitHub Mac (macOS 15.8.3) |
| How it was tested | The Mac's web proxy setting pointed at the recorder of Host/devicelab_bridge.py (--record-proxy); the app's real-browser code read the records through the bridge with its key |
| Evidence | The proxy passes https on unread, so it knows only the host, start and end: no address path, no status code. In this run 5 encrypted connection(s) of the Mac passed (hosts: devicelab-site.test, updates.cdn-apple.com); none has a status code in the record. For https pages the list falls back to Safari's own page records, with their limits. The test website here is plain http. |
| Where the evidence is | ci-results: lab-safari-proxy-mac.json and .log, bridge-proxy.log (`genuine/lab-safari-proxy-mac.json`) |
| Limitations | The proxy passes https on unread, so it knows only the host, start and end: no address path, no status code. In this run 5 encrypted connection(s) of the Mac passed (hosts: devicelab-site.test, updates.cdn-apple.com); none has a status code in the record. For https pages the list falls back to Safari's own page records, with their limits. The test website here is plain http. |
| Independently verified | yes: the test website's own request record |

### Safari on the iOS Simulator: network through the bridge's recording proxy: A request to this computer itself (127.0.0.1)

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | Safari on the iOS Simulator, genuine Safari under Apple's safaridriver on a GitHub Mac (macOS 15.8.3); the iPhone is Apple's iOS Simulator (virtual), not a handset |
| How it was tested | The Mac's web proxy setting pointed at the recorder of Host/devicelab_bridge.py (--record-proxy); the app's real-browser code read the records through the bridge with its key |
| Evidence | Safari never sends requests for its own computer through a proxy, so the proxy cannot list them. In this page that was the image at 127.0.0.1:9; listed from: nowhere. |
| Where the evidence is | ci-results: lab-safari-proxy-simulator.json and .log, bridge-proxy.log (`genuine/lab-safari-proxy-simulator.json`) |
| Limitations | Safari never sends requests for its own computer through a proxy, so the proxy cannot list them. In this page that was the image at 127.0.0.1:9; listed from: nowhere. |
| Independently verified | yes: the test website's own request record |

### Safari on the iOS Simulator: network through the bridge's recording proxy: Status codes of encrypted (https) requests

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | Safari on the iOS Simulator, genuine Safari under Apple's safaridriver on a GitHub Mac (macOS 15.8.3); the iPhone is Apple's iOS Simulator (virtual), not a handset |
| How it was tested | The Mac's web proxy setting pointed at the recorder of Host/devicelab_bridge.py (--record-proxy); the app's real-browser code read the records through the bridge with its key |
| Evidence | The proxy passes https on unread, so it knows only the host, start and end: no address path, no status code. In this run 19 encrypted connection(s) of the Mac passed (hosts: devicelab-site.test, updates.cdn-apple.com); none has a status code in the record. For https pages the list falls back to Safari's own page records, with their limits. The test website here is plain http. |
| Where the evidence is | ci-results: lab-safari-proxy-simulator.json and .log, bridge-proxy.log (`genuine/lab-safari-proxy-simulator.json`) |
| Limitations | The proxy passes https on unread, so it knows only the host, start and end: no address path, no status code. In this run 19 encrypted connection(s) of the Mac passed (hosts: devicelab-site.test, updates.cdn-apple.com); none has a status code in the record. For https pages the list falls back to Safari's own page records, with their limits. The test website here is plain http. |
| Independently verified | yes: the test website's own request record |

### Genuine Safari on the iOS Simulator D1: Network: the redirect of the page load

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Shown: /redirect?d=safarisimctl&to=%2Fnet-test%3Fd%3Dsafarisimctl led to /net-test?d=safarisimctl (the address DeviceLab opened, and the browser's count of 1 redirect for this page load). Not shown: the redirect's own status code (302), which Safari does not give. |
| Where the evidence is | lab-safari-simulator.json and .log on the results branch (`genuine/lab-safari-simulator.json`) |
| Limitations | Shown: /redirect?d=safarisimctl&to=%2Fnet-test%3Fd%3Dsafarisimctl led to /net-test?d=safarisimctl (the address DeviceLab opened, and the browser's count of 1 redirect for this page load). Not shown: the redirect's own status code (302), which Safari does not give. |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on the iOS Simulator D1: Network inspection as a whole in this browser

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Real requests of the real Safari session, from two of its own records. Limits: Requests of the page load itself are known from the browser's timing list only: address, type, start, duration and size. Safari leaves the status code and the method out of that list. The status code of the page itself is not given by Safari. Redirects of the page load: Safari gives their number for the same website only, not their addresses or codes. Redirects that pass through another website are not shown at all. Requests the page makes by script (fetch, XMLHttpRequest) after the recorder is in place are complete: method, status, failure, start and end, also while still under way. Images, styles and scripts that fail after the recorder is in place are listed as failed, without the reason (Safari gives the page none). Safari's event stream (WebDriver BiDi) accepts a network subscription and then sends no ne… |
| Where the evidence is | lab-safari-simulator.json and .log on the results branch (`genuine/lab-safari-simulator.json`) |
| Limitations | Real requests of the real Safari session, from two of its own records. Limits: Requests of the page load itself are known from the browser's timing list only: address, type, start, duration and size. Safari leaves the status code and the method out of that list. The status code of the page itself is not given by Safari. Redirects of the page load: Safari gives their number for the same website only, not their addresses or codes. Redirects that pass through another website are not shown at all. Requests the page makes by script (fetch, XMLHttpRequest) after the recorder is in place are complete: method, status, failure, start and end, also while still under way. Images, styles and scripts that fail after the recorder is in place are listed as failed, without the reason (Safari gives the page none). Safari's event stream (WebDriver BiDi) accepts a network subscription and then sends no ne… |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on the iOS Simulator D1: Console and page errors as a whole in this browser

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | Sources: the browser's own event stream (WebDriver BiDi); a recorder DeviceLab placed in the page after it loaded. Limits: The browser's event stream gives the message, level and time of every console call and uncaught error, also during the page load, but no file, line or stack. The recorder adds file, line, column and stack, but only for messages after it was placed in the page. |
| Where the evidence is | lab-safari-simulator.json and .log on the results branch (`genuine/lab-safari-simulator.json`) |
| Limitations | Sources: the browser's own event stream (WebDriver BiDi); a recorder DeviceLab placed in the page after it loaded. Limits: The browser's event stream gives the message, level and time of every console call and uncaught error, also during the page load, but no file, line or stack. The recorder adds file, line, column and stack, but only for messages after it was placed in the page. |
| Independently verified | no: read from the browser or device under test |

### Genuine Safari on the iOS Simulator D1: The driver's own tap reaches the page

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | safari check on macOS 15.8.3 |
| How it was tested | The app's own real-browser code, built as a command-line program, against a local test website |
| Evidence | In this browser the driver's tap produced no click on the page, so DeviceLab clicked by a script instead and says so. The click works, but the page can tell it was not a finger (the event is not marked as trusted). Real finger input on the simulator is done by the touch agent instead (see the native-touch check). |
| Where the evidence is | lab-safari-simulator.json and .log on the results branch (`genuine/lab-safari-simulator.json`) |
| Limitations | In this browser the driver's tap produced no click on the page, so DeviceLab clicked by a script instead and says so. The click works, but the page can tell it was not a finger (the event is not marked as trusted). Real finger input on the simulator is done by the touch agent instead (see the native-touch check). |
| Independently verified | no: read from the browser or device under test |

### Detection D1: Stylesheet @media resolution follows profile

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | @media (min-resolution: 3dppx) applied = true; profile DPR 2.0. Verified not working in the built-in browser: style sheets use this iPhone's real screen density (3.0x) and iOS has no setting to change it. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | @media (min-resolution: 3dppx) applied = true; profile DPR 2.0. Verified not working in the built-in browser: style sheets use this iPhone's real screen density (3.0x) and iOS has no setting to change it. |
| Independently verified | no: read from the app or browser under test |

### Detection D2: Accept-Language of images and style sheets

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | Built-in browser sent 'en-US,en;q=0.9', configured 'en-GB,en;q=0.9'. Verified not working in the built-in browser: WebKit requests sub-resources with the iPhone's own language and iOS gives apps no per-device setting. The real-browser check for this device is in the Real engine section. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | Built-in browser sent 'en-US,en;q=0.9', configured 'en-GB,en;q=0.9'. Verified not working in the built-in browser: WebKit requests sub-resources with the iPhone's own language and iOS gives apps no per-device setting. The real-browser check for this device is in the Real engine section. |
| Independently verified | no: read from the app or browser under test |

### Detection D2: Engine signals consistent with Chrome/Samsung UA

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | window.chrome=0, userAgentData=<null>, WebGL 'Apple GPU'. Verified not working in the built-in browser: iOS requires WebKit, and DeviceLab does not fake Chrome's signals. The real-browser check for this device is in the Real engine section. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | window.chrome=0, userAgentData=<null>, WebGL 'Apple GPU'. Verified not working in the built-in browser: iOS requires WebKit, and DeviceLab does not fake Chrome's signals. The real-browser check for this device is in the Real engine section. |
| Independently verified | no: read from the app or browser under test |

### Detection D3: Accept-Language of images and style sheets

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | Built-in browser sent 'en-US,en;q=0.9', configured 'hi-IN,hi;q=0.9'. Verified not working in the built-in browser: WebKit requests sub-resources with the iPhone's own language and iOS gives apps no per-device setting. The real-browser check for this device is in the Real engine section. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | Built-in browser sent 'en-US,en;q=0.9', configured 'hi-IN,hi;q=0.9'. Verified not working in the built-in browser: WebKit requests sub-resources with the iPhone's own language and iOS gives apps no per-device setting. The real-browser check for this device is in the Real engine section. |
| Independently verified | no: read from the app or browser under test |

### Detection D3: Engine signals consistent with Chrome/Samsung UA

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | window.chrome=0, userAgentData=<null>, WebGL 'Apple GPU'. Verified not working in the built-in browser: iOS requires WebKit, and DeviceLab does not fake Chrome's signals. The real-browser check for this device is in the Real engine section. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | window.chrome=0, userAgentData=<null>, WebGL 'Apple GPU'. Verified not working in the built-in browser: iOS requires WebKit, and DeviceLab does not fake Chrome's signals. The real-browser check for this device is in the Real engine section. |
| Independently verified | no: read from the app or browser under test |

### Detection D4: Accept-Language of images and style sheets

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | Built-in browser sent 'en-US,en;q=0.9', configured 'de-DE,de;q=0.9'. Verified not working in the built-in browser: WebKit requests sub-resources with the iPhone's own language and iOS gives apps no per-device setting. The real-browser check for this device is in the Real engine section. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | Built-in browser sent 'en-US,en;q=0.9', configured 'de-DE,de;q=0.9'. Verified not working in the built-in browser: WebKit requests sub-resources with the iPhone's own language and iOS gives apps no per-device setting. The real-browser check for this device is in the Real engine section. |
| Independently verified | no: read from the app or browser under test |

### Detection D4: Engine signals consistent with Chrome/Samsung UA

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | window.chrome=0, userAgentData=<null>, WebGL 'Apple GPU'. Verified not working in the built-in browser: iOS requires WebKit, and DeviceLab does not fake Chrome's signals. The real-browser check for this device is in the Real engine section. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | window.chrome=0, userAgentData=<null>, WebGL 'Apple GPU'. Verified not working in the built-in browser: iOS requires WebKit, and DeviceLab does not fake Chrome's signals. The real-browser check for this device is in the Real engine section. |
| Independently verified | no: read from the app or browser under test |

### Detection D5: Accept-Language of images and style sheets

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | Built-in browser sent 'en-US,en;q=0.9', configured 'zh-CN,zh;q=0.9'. Verified not working in the built-in browser: WebKit requests sub-resources with the iPhone's own language and iOS gives apps no per-device setting. The real-browser check for this device is in the Real engine section. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | Built-in browser sent 'en-US,en;q=0.9', configured 'zh-CN,zh;q=0.9'. Verified not working in the built-in browser: WebKit requests sub-resources with the iPhone's own language and iOS gives apps no per-device setting. The real-browser check for this device is in the Real engine section. |
| Independently verified | no: read from the app or browser under test |

### Detection D5: Engine signals consistent with Chrome/Samsung UA

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | window.chrome=0, userAgentData=<null>, WebGL 'Apple GPU'. Verified not working in the built-in browser: iOS requires WebKit, and DeviceLab does not fake Chrome's signals. The real-browser check for this device is in the Real engine section. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | window.chrome=0, userAgentData=<null>, WebGL 'Apple GPU'. Verified not working in the built-in browser: iOS requires WebKit, and DeviceLab does not fake Chrome's signals. The real-browser check for this device is in the Real engine section. |
| Independently verified | no: read from the app or browser under test |

### Network route: Raw 127.0.0.1 address uses the proxy

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | iOS sends 127.0.0.1 traffic directly; it never leaves the phone, so no IP address is exposed (127.0.0.1:8765: site saw 127.0.0.1; proxy log +0 ) |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | iOS sends 127.0.0.1 traffic directly; it never leaves the phone, so no IP address is exposed (127.0.0.1:8765: site saw 127.0.0.1; proxy log +0 ) |
| Independently verified | no: read from the app or browser under test |

## NOT TESTED (3)

### Several Android systems at the same time: Five environments at once on one machine

| | |
|---|---|
| Result | **NOT TESTED** |
| Browser / device | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () |
| How it was tested | The app's own bridge client and real-browser code, through Host/devicelab_bridge.py with real adb, emulator and ChromeDriver |
| Evidence | Not run here. Device 1 is the iPhone, whose Safari runs on a Mac (tested there); devices 2 to 5 are the Android ones, of which 4 ran together on this machine (4 processor cores, 15983 MB of memory). |
| Where the evidence is | ci-results-fleet: lab-fleet.json, lab-fleet.log, fleet-*-browser.png, fleet-*-screen.png, fleet-*-logcat.txt, bridge.log (`genuine/lab-fleet.json`) |
| Limitations | Not run here. Device 1 is the iPhone, whose Safari runs on a Mac (tested there); devices 2 to 5 are the Android ones, of which 4 ran together on this machine (4 processor cores, 15983 MB of memory). |
| Independently verified | yes: the test website's own record of what each system sent |

### iOS Simulator: real finger and keyboard input (Apple XCUITest): Native touch on a physical iPhone

| | |
|---|---|
| Result | **NOT TESTED** |
| Browser / device | Apple's iOS Simulator (a virtual iPhone, not a handset) with its own Safari, on a GitHub Mac (macOS 15.8.3) |
| How it was tested | Touch commands sent through the bridge to the XCUITest agent (Host/TouchAgent); no WebDriver session and no script in the page |
| Evidence | No physical iPhone is attached to the test machine. It would also need the agent signed with the owner's Apple developer account; the bridge says so instead of trying. |
| Where the evidence is | ci-results: lab-simulator-bridge.json, simulator-touch-before.png, simulator-touch-after.png, bridge-logs-mac/ (`genuine/lab-simulator-bridge.json`) |
| Limitations | No physical iPhone is attached to the test machine. It would also need the agent signed with the owner's Apple developer account; the bridge says so instead of trying. |
| Independently verified | yes: the test website's own record of the events it saw (each marked trusted or not by Safari) |

### Interactivity: Run ordinary mobile apps inside a device

| | |
|---|---|
| Result | **NOT TESTED** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | No test was run, because the built-in devices cannot do this by design. Each device is a browser environment, not a phone operating system. Native Android/iOS apps cannot run in it. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | No test was run, because the built-in devices cannot do this by design. Each device is a browser environment, not a phone operating system. Native Android/iOS apps cannot run in it. |
| Independently verified | no: nothing was tested |

## PASS, by area

| Area | Browser / device | PASS | Independently verified |
|---|---|---|---|
| Android Chrome D2 (`genuine/lab-android.json`) | android check on Android 14 (API 34), device model sdk_gphone64_x86_64, Chrome versionName=113.0.5672.136 | 33 | 5 |
| Android Chrome D3 (`genuine/lab-android.json`) | android check on Android 14 (API 34), device model sdk_gphone64_x86_64, Chrome versionName=113.0.5672.136 | 10 | 0 |
| Android Chrome D4 (`genuine/lab-android.json`) | android check on Android 14 (API 34), device model sdk_gphone64_x86_64, Chrome versionName=113.0.5672.136 | 10 | 0 |
| Android Chrome D5 (`genuine/lab-android.json`) | android check on Android 14 (API 34), device model sdk_gphone64_x86_64, Chrome versionName=113.0.5672.136 | 10 | 0 |
| Desktop Chrome, device profile D2 (`genuine/lab-desktop.json`) | desktop check on the test machine | 25 | 5 |
| Desktop Chrome, own identity D4 (`genuine/lab-desktop.json`) | desktop check on the test machine | 32 | 5 |
| Five genuine browsers at the same time (`genuine/lab-desktop.json`) | desktop check on the test machine | 4 | 0 |
| Several Android systems at the same time (`genuine/lab-fleet.json`) | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () | 17 | 5 |
| Android phone with apps (Appium), D4 (`genuine/lab-phone.json`) | phone check on Android 14 (API 34), device model sdk_gphone64_x86_64, Chrome versionName=113.0.5672.136 | 20 | 0 |
| Genuine Safari on a Mac D1 (`genuine/lab-safari-mac.json`) | safari check on macOS 15.8.3 | 36 | 6 |
| Safari on a Mac: network through the bridge's recording proxy (`genuine/lab-safari-proxy-mac.json`) | Safari on a Mac, genuine Safari under Apple's safaridriver on a GitHub Mac (macOS 15.8.3) | 14 | 14 |
| Safari on the iOS Simulator: network through the bridge's recording proxy (`genuine/lab-safari-proxy-simulator.json`) | Safari on the iOS Simulator, genuine Safari under Apple's safaridriver on a GitHub Mac (macOS 15.8.3); the iPhone is Apple's iOS Simulator (virtual), not a han… | 14 | 14 |
| Genuine Safari on the iOS Simulator D1 (`genuine/lab-safari-simulator.json`) | safari check on macOS 15.8.3 | 38 | 7 |
| Bridge on a Mac: encrypted link to the iOS Simulator (`genuine/lab-simulator-bridge.json`) | Apple's iOS Simulator (a virtual iPhone, not a handset) with its own Safari, on a GitHub Mac (macOS 15.8.3) | 5 | 0 |
| iOS Simulator Safari through the bridge: event stream (`genuine/lab-simulator-bridge.json`) | Apple's iOS Simulator (a virtual iPhone, not a handset) with its own Safari, on a GitHub Mac (macOS 15.8.3) | 3 | 0 |
| iOS Simulator: real finger and keyboard input (Apple XCUITest) (`genuine/lab-simulator-bridge.json`) | Apple's iOS Simulator (a virtual iPhone, not a handset) with its own Safari, on a GitHub Mac (macOS 15.8.3) | 10 | 8 |
| Accounts D1 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 5 | 0 |
| Accounts D2 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 6 | 0 |
| Accounts D3 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 6 | 0 |
| Accounts D4 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 6 | 0 |
| Accounts D5 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 6 | 0 |
| Android phone (stand-in Appium) (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 24 | 0 |
| Claude API: streaming and key (`qa-report.json`) | The app in Apple's iOS Simulator with a stand-in for the Anthropic API on the test machine (no real key was available) | 9 | 0 |
| Claude input (`qa-report.json`) | The app in Apple's iOS Simulator with a stand-in for the Anthropic API on the test machine (no real key was available) | 6 | 0 |
| Claude loop (`qa-report.json`) | The app in Apple's iOS Simulator with a stand-in for the Anthropic API on the test machine (no real key was available) | 28 | 0 |
| Claude permissions (`qa-report.json`) | The app in Apple's iOS Simulator with a stand-in for the Anthropic API on the test machine (no real key was available) | 5 | 0 |
| Claude safety (`qa-report.json`) | The app in Apple's iOS Simulator with a stand-in for the Anthropic API on the test machine (no real key was available) | 12 | 0 |
| Claude tools (`qa-report.json`) | The app in Apple's iOS Simulator with a stand-in for the Anthropic API on the test machine (no real key was available) | 14 | 0 |
| Dates (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 1 | 0 |
| Dates D1 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 6 | 0 |
| Dates D2 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 6 | 0 |
| Dates D5 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 6 | 0 |
| Detection (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 1 | 0 |
| Detection D1 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 19 | 0 |
| Detection D2 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 18 | 0 |
| Detection D3 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 18 | 0 |
| Detection D4 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 18 | 0 |
| Detection D5 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 18 | 0 |
| Device identity: rules (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 9 | 0 |
| Device identity: simulation on a real page (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 14 | 2 |
| Devices (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 2 | 0 |
| Dialogs (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 7 | 0 |
| Domains (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 1 | 0 |
| Downloads (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 3 | 0 |
| Five genuine environments (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 22 | 3 |
| Guard (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 3 | 0 |
| Independence (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 5 | 0 |
| Interactivity (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 12 | 0 |
| Isolation (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 14 | 5 |
| Location (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 1 | 0 |
| Navigation (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 1 | 0 |
| Network (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 6 | 0 |
| Network route (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 14 | 0 |
| Performance (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 5 | 0 |
| Pop-ups (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 4 | 0 |
| Power (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 1 | 0 |
| Privacy (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 9 | 0 |
| QA report rules (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 4 | 1 |
| Real Claude API (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 7 | 0 |
| Real engine (`qa-report.json`) | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator | 14 | 0 |
| Real engine D1 (`qa-report.json`) | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator | 8 | 0 |
| Real engine D2 (`qa-report.json`) | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator | 9 | 0 |
| Real engine D3 (`qa-report.json`) | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator | 9 | 0 |
| Real engine D4 (`qa-report.json`) | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator | 9 | 0 |
| Real engine D5 (`qa-report.json`) | Genuine Chrome (ChromeDriver) on the test Mac, driven by the app running in Apple's iOS Simulator | 9 | 0 |
| Reliability (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 1 | 0 |
| Safari inspection (reading code) (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 15 | 0 |
| Saved data (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 2 | 0 |
| Security (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 3 | 0 |
| Setup (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 4 | 0 |
| Signal report (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 1 | 0 |
| Signal report D1 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 4 | 0 |
| Signal report D2 (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 4 | 0 |
| Simulator touch (app rules) (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 3 | 0 |
| Simultaneous (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 2 | 0 |
| Site-owner authorization (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 25 | 0 |
| Stability (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 1 | 0 |
| Tests (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 8 | 0 |
| Traffic (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 2 | 0 |
| UI (`qa-report.json`) | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac | 1 | 0 |

## Incomplete entries

None: every result has all fields.

