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
| PASS | 727 |
| PARTLY | 20 |
| BLOCKED | 26 |
| FAIL | 2 |
| NOT TESTED | 4 |
| all | 779 |

## Which test runs these files come from

| Files | Test run | Machine |
|---|---|---|
| `qa-report.json`, `genuine/lab-safari-mac.json`, `genuine/lab-safari-simulator.json`, `genuine/lab-simulator-bridge.json`, `genuine/app-tests-mac.txt`, `genuine/bridge-tests-mac.txt` | GitHub run 48863591629 (11 December 2026), finished with success. App tests: 25 test groups, 0 failures. Bridge tests on the Mac: 48 of 48. | GitHub cloud Mac, Xcode, iOS Simulator (Safari 26.2), Safari 27.2 |
| `genuine/lab-desktop.json`, `genuine/lab-android.json`, `genuine/lab-phone.json` | GitHub run 48863589429, job "android" | GitHub Linux machine, 2 processor cores, 7.7 GB memory; Google's Android Emulator, Android 14 |
| `genuine/lab-fleet.json`, `genuine/bridge-tests-linux.txt` | GitHub run 48863589429, job "fleet". This job ended with 2 FAIL (shown below, unchanged). | Same kind of Linux machine |

About the 2 FAIL results in `genuine/lab-fleet.json`: two Android systems asked the bridge for Chrome at the same
moment, and the second one was sent to the Chrome driver before the driver was ready. That was a real bug in
`Host/devicelab_bridge.py`. It is fixed, and a new bridge test covers it (49 of 49 bridge tests pass on the
development machine). **The fix has not been confirmed on Android emulators yet**: the next run (48865671902) was not
started by GitHub, with the message "recent account payments have failed or your spending limit needs to be
increased". Until a new run succeeds, the two results stay FAIL, and "a system disappears and comes back" stays
NOT TESTED for several systems.


## By result file

| File | PASS | PARTLY | BLOCKED | FAIL | NOT TESTED |
|---|---|---|---|---|---|
| `genuine/lab-android.json` | 63 | 0 | 4 | 0 | 0 |
| `genuine/lab-desktop.json` | 61 | 0 | 0 | 0 | 0 |
| `genuine/lab-fleet.json` | 7 | 2 | 1 | 2 | 2 |
| `genuine/lab-phone.json` | 18 | 0 | 0 | 0 | 0 |
| `genuine/lab-safari-mac.json` | 36 | 4 | 5 | 0 | 0 |
| `genuine/lab-safari-simulator.json` | 38 | 4 | 4 | 0 | 0 |
| `genuine/lab-simulator-bridge.json` | 18 | 0 | 2 | 0 | 1 |
| `qa-report.json` | 486 | 10 | 10 | 0 | 1 |

Of the 727 PASS results, 47 were confirmed by something other than the tested program (the test website's own record). The rest were read from the app, browser or device under test.

## FAIL (2)

### Several Android systems at the same time: A genuine Chrome opens on every system, all started together

| | |
|---|---|
| Result | **FAIL** |
| Browser / device | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () |
| How it was tested | The app's own bridge client and real-browser code, through Host/devicelab_bridge.py with real adb, emulator and ChromeDriver |
| Evidence | D2 emulator-5554: chrome 113.0.5672.136 on android, session 4ae401cc; D3 emulator-5556: did not start: Real browser: unknown error (The driver program behind the bridge did not answer: [Errno 111] Connection refused) |
| Where the evidence is | ci-results-fleet: lab-fleet.json, lab-fleet.log, fleet-*-browser.png, fleet-*-screen.png, fleet-*-logcat.txt, bridge.log (`genuine/lab-fleet.json`) |
| Limitations | D2 emulator-5554: chrome 113.0.5672.136 on android, session 4ae401cc; D3 emulator-5556: did not start: Real browser: unknown error (The driver program behind the bridge did not answer: [Errno 111] Connection refused) |
| Independently verified | no: the browsers' own answers |

### Several Android systems at the same time: All of them worked at the same moment (their busy times overlap)

| | |
|---|---|
| Result | **FAIL** |
| Browser / device | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () |
| How it was tested | The app's own bridge client and real-browser code, through Host/devicelab_bridge.py with real adb, emulator and ChromeDriver |
| Evidence | D2: 20:04:24.443 to 20:04:33.517 (UTC); all busy together from 20:04:24.443 to 20:04:33.517 |
| Where the evidence is | ci-results-fleet: lab-fleet.json, lab-fleet.log, fleet-*-browser.png, fleet-*-screen.png, fleet-*-logcat.txt, bridge.log (`genuine/lab-fleet.json`) |
| Limitations | D2: 20:04:24.443 to 20:04:33.517 (UTC); all busy together from 20:04:24.443 to 20:04:33.517 |
| Independently verified | partly: the times are this program's; the website's record below shows the requests |

## BLOCKED (26)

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

### Real Claude API: A real command through the real Anthropic API

| | |
|---|---|
| Result | **BLOCKED** |
| Browser / device | DeviceLab's built-in device (WKWebView emulation, not a handset) inside the app, running in Apple's iOS Simulator on a GitHub Mac |
| How it was tested | XCTest inside the app, against a local test website that records every request it receives |
| Evidence | No API key was given to the test run (repository secret ANTHROPIC_API_KEY is not set). The other Claude checks use a stand-in for the API and do not prove the real service works. |
| Where the evidence is | branch ci-results: qa-report.json (this entry), xcodebuild-summary.txt, qa-run-info.json and the saved screenshots (`qa-report.json`) |
| Limitations | No API key was given to the test run (repository secret ANTHROPIC_API_KEY is not set). The other Claude checks use a stand-in for the API and do not prove the real service works. |
| Independently verified | no: read from the app or browser under test |

## PARTLY (20)

### Several Android systems at the same time: Tested capacity: how many Android systems ran at once

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () |
| How it was tested | The app's own bridge client and real-browser code, through Host/devicelab_bridge.py with real adb, emulator and ChromeDriver |
| Evidence | 2 at once: asked for 4; 4 exist; 2 finished starting within 153 s (limit 480 s), each with 1536 MB and 1 processor core(s), started one after the other. Serials: emulator-5554, emulator-5556 |
| Where the evidence is | ci-results-fleet: lab-fleet.json, lab-fleet.log, fleet-*-browser.png, fleet-*-screen.png, fleet-*-logcat.txt, bridge.log (`genuine/lab-fleet.json`) |
| Limitations | 2 at once: asked for 4; 4 exist; 2 finished starting within 153 s (limit 480 s), each with 1536 MB and 1 processor core(s), started one after the other. Serials: emulator-5554, emulator-5556 |
| Independently verified | no: counted from the bridge's device list |

### Several Android systems at the same time: Four Android systems at once (devices 2 to 5)

| | |
|---|---|
| Result | **PARTLY** |
| Browser / device | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () |
| How it was tested | The app's own bridge client and real-browser code, through Host/devicelab_bridge.py with real adb, emulator and ChromeDriver |
| Evidence | 2 ran together on this machine (2 processor cores, 7776 MB of memory). The bridge answered: Not enough free memory for another emulator: 1355 MB are free and it needs about 2736 MB (2 running now). This computer's capacity is reached. The number is a setting (bridge: --max-emulators; test: LAB_FLEET_WANT); a computer with about 2 GB of free memory and one processor core per emulator runs more. |
| Where the evidence is | ci-results-fleet: lab-fleet.json, lab-fleet.log, fleet-*-browser.png, fleet-*-screen.png, fleet-*-logcat.txt, bridge.log (`genuine/lab-fleet.json`) |
| Limitations | 2 ran together on this machine (2 processor cores, 7776 MB of memory). The bridge answered: Not enough free memory for another emulator: 1355 MB are free and it needs about 2736 MB (2 running now). This computer's capacity is reached. The number is a setting (bridge: --max-emulators; test: LAB_FLEET_WANT); a computer with about 2 GB of free memory and one processor core per emulator runs more. |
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

## NOT TESTED (4)

### Several Android systems at the same time: Five environments at once on one machine

| | |
|---|---|
| Result | **NOT TESTED** |
| Browser / device | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () |
| How it was tested | The app's own bridge client and real-browser code, through Host/devicelab_bridge.py with real adb, emulator and ChromeDriver |
| Evidence | Not run here. Device 1 is the iPhone, whose Safari runs on a Mac (tested there); devices 2 to 5 are the Android ones, of which 2 ran together on this machine (2 processor cores, 7776 MB of memory). |
| Where the evidence is | ci-results-fleet: lab-fleet.json, lab-fleet.log, fleet-*-browser.png, fleet-*-screen.png, fleet-*-logcat.txt, bridge.log (`genuine/lab-fleet.json`) |
| Limitations | Not run here. Device 1 is the iPhone, whose Safari runs on a Mac (tested there); devices 2 to 5 are the Android ones, of which 2 ran together on this machine (2 processor cores, 7776 MB of memory). |
| Independently verified | yes: the test website's own record of what each system sent |

### Several Android systems at the same time: A system disappears and comes back

| | |
|---|---|
| Result | **NOT TESTED** |
| Browser / device | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () |
| How it was tested | The app's own bridge client and real-browser code, through Host/devicelab_bridge.py with real adb, emulator and ChromeDriver |
| Evidence | Fewer than two systems were running, so there was nothing to compare against. |
| Where the evidence is | ci-results-fleet: lab-fleet.json, lab-fleet.log, fleet-*-browser.png, fleet-*-screen.png, fleet-*-logcat.txt, bridge.log (`genuine/lab-fleet.json`) |
| Limitations | Fewer than two systems were running, so there was nothing to compare against. |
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
| Several Android systems at the same time (`genuine/lab-fleet.json`) | Google's Android Emulator (virtual phones, not handsets) with Chrome for Android, on a GitHub Linux machine () | 7 | 2 |
| Android phone with apps (Appium), D4 (`genuine/lab-phone.json`) | phone check on Android 14 (API 34), device model sdk_gphone64_x86_64, Chrome versionName=113.0.5672.136 | 18 | 0 |
| Genuine Safari on a Mac D1 (`genuine/lab-safari-mac.json`) | safari check on macOS 15.8.3 | 36 | 6 |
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

