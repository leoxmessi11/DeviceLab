# Final acceptance test: Device Identity Simulation and Compatibility Testing

Date: 12 December 2026. Every result below comes from an automatic test run on GitHub's cloud machines.
Nothing here was typed in by hand: each line points to the saved result file and the run that made it.

Three results are used, as asked:

* **PASS**: tested, and it worked, with evidence.
* **PARTIAL**: some of it works; what is missing is said, with the reason.
* **FAIL**: does not work.

A fourth word appears where nothing could be tested at all: **NOT TESTED** (it never counts as a pass).

## Where the tests ran

| Machine | What ran there | Run |
|---|---|---|
| GitHub cloud Mac, iOS Simulator (iPhone 17 Pro, iOS 26.2) | The real DeviceLab app with all its tests inside it (26 test groups), genuine Safari on the Mac and on the simulator, the bridge, the recording proxy | 48921043720 |
| GitHub cloud Linux machine, Google's Android Emulator (Android 14) | Genuine Chrome for Android, the whole phone through Appium, four Android systems at once through the bridge, genuine Chrome on Linux | 48921043744 |

The test website (`Tests/Fixture/server.py`) is the witness: it records every request it receives and every
event a page reports, so results do not rest on the word of the program that did the action.

## The nine requirements

| # | Requirement | Result | Evidence |
|---|---|---|---|
| 1 | Genuine browser traffic | **PASS** | Android Chrome (4 devices): the user agent read from the browser before anything was added, then the same agent plus the `DeviceLab-Test` tag on every request the website received; client hints are the browser's own ("Android", Chrome 113). The browser's own DevTools network log and the website's record agree (no request missing). Safari (Mac and iOS Simulator): the recording proxy passes Safari's request on unchanged: the website received Safari's own user agent, with no `Via` or `X-Forwarded-For` header. `lab-android.json`, `lab-safari-proxy-*.json` |
| 2 | Genuine Android Chrome | **PASS** (on Google's Android Emulator) | Chrome 113.0.5672.136 for Android (`versionName` read from the system by adb) on Android 14, API 34. Chrome itself reports platform "Android". Four of these ran at once. Physical handsets: see the last table. `lab-android.json`, `lab-fleet.json` (all in `Docs/qa/genuine/`) |
| 3 | Device identity accuracy | **PARTIAL** | What can be made real is real and measured: in genuine Android Chrome each virtual phone now has the profile's screen (Galaxy S25 Ultra 1440 × 3120 px at density 600; Chrome measured 385 × 833 CSS px at pixel ratio 3.75, `device-width` query exact; vivo X200 Pro 420 × 934, Pixel 9 Pro 427 × 952, Xiaomi 15 Ultra 412 × 915). Language, time zone and coordinates of the profile reach the page and every request. In the built-in browser (Apple WebKit) the page and the website receive the profile's user agent, screen 360 × 780, pixel ratio 3 and platform (Galaxy S24 test), **labelled as emulated**. Missing, and said everywhere: the emulator reports its own model (`sdk_gphone64_x86_64`), not "SM-S938B"; in WebKit the engine, client hints, TLS/HTTP-2 fingerprint and Chrome-only objects stay WebKit's (never imitated). |
| 4 | Five independent devices | **PASS** | Five devices with different profiles, each with its own cookies, storage and settings, checked by the website (app tests 1 and 3). Five genuine Chrome browsers at once with five tagged identities and separate cookies and storage (61 of 61). Four Android systems, each its own Android installation (own system fingerprint), with separate cookies and storage confirmed by the website. |
| 5 | Concurrent operation | **PARTIAL** | Five genuine browsers worked at the same time (desktop Chrome, all five devices). Four genuine Android systems worked at the same time (their busy times overlap, recorded to the millisecond; one was stopped and came back while the others kept working). Not done: all five with the iPhone at once, because the iPhone side (Safari) needs a Mac and the Android side needs Linux with KVM; GitHub's Macs cannot run the Android emulator. |
| 6 | Network requests | **PASS** | Android Chrome: redirect (302 and where it led), page (200, time, size), missing file (404), failed request with Chrome's error, script request, all from Chrome's own log and matching the website's record. Safari: the bridge's recording proxy lists every plain-http request with method, status code, redirect, size, timing and failures (14 PASS on the Mac, 14 PASS on the simulator); https status codes stay unreadable to the proxy (PARTLY, by design: the proxy does not break encryption). |
| 7 | Touch behaviour | **PASS** | Android: a real finger tap through Android's own input on a web page in Chrome; the website received `touchstart`, `pointerdown`, `pointerup`, `touchend`, `click`, all `isTrusted`, pointer type `touch`; a finger swipe scrolled the page (scroll position 544). iOS Simulator: Apple's XCUITest finger taps, typing and swipes, all trusted (18 PASS). Built-in browser: the iPhone's real touch support (5 touch points, coarse pointer). One honest limit, reported as PARTLY: Chrome on the emulator says its pointer is "fine", not "coarse", because the emulator's input device is not a handset's touchscreen. |
| 8 | Browser reporting | **PASS** | The app and its reports never call WebKit "Android Chrome" and never call a simulated or virtual phone physical (identity tests: 23 of 23). Each real browser is named for what it reports itself: "virtual phone: a genuine Android system on an emulator" for all four emulators. Each report has a section "what was simulated and what was not". |
| 9 | Website compatibility across profiles | **PASS** | The same responsive page (two columns from 400 CSS px) in four genuine Android Chrome browsers, each at its profile's screen: Galaxy S25 Ultra 384 px → 1 column; vivo 420, Pixel 427, Xiaomi 412 → 2 columns; no sideways scrolling on any; a wide picture shrank to fit. Pictures: `fleet-D2…D5-layout.png`. In the built-in browser the five-device compatibility test ran on all five, found the broken link on every device and compared the devices. |

## What genuinely needs real hardware

| Item | Result | What is needed |
|---|---|---|
| Physical Samsung Galaxy S25 Ultra, vivo X200 Pro, Google Pixel 9 Pro, Xiaomi 15 Ultra | **NOT TESTED** | The phones themselves, connected by USB to a computer running the bridge (`Docs/BRIDGE.md`), or a paid real-device cloud. The code path is the same one the emulators used; the bridge reads the phone's own model and never changes a physical phone's screen. |
| Physical iPhone 8 | **NOT TESTED** | An iPhone and a Mac with Xcode. |
| The pointer kind on a handset | **PARTIAL** | Needs a physical phone to read Chrome's real value. |

## What was found and fixed during this work

* The identity test (test 25) existed but never ran: the test project in `Tests/HostApp` did not list its file.
  The workflow now writes the test project from the files that exist, and fails when fewer tests ran than are written.
* The Safari proxy check for a failed request first used port 9, which browsers block as unsafe, so Safari never
  sent the request. It now uses an ordinary closed port and passes.
* The four-phone check first expected Chrome on the emulator to report a coarse pointer and failed; the emulator
  reports "fine". The check now records the real value as PARTIAL instead of expecting what a handset reports.
* In one Mac run (48918335152) the existing check "Open a new tab" failed once; it passed in the run before and in
  the final run with the same app code. Its evidence was made more detailed so that a repeat explains itself; the
  check was not loosened.

## All results together

Saved results of the final runs, counted by `Tests/Report/make_report.py` ([QA_RESULTS.md](QA_RESULTS.md)):
**848 results: 797 PASS, 23 PARTLY, 25 BLOCKED, 0 FAIL, 3 NOT TESTED.** Every BLOCKED one needs a physical phone,
a person, or something Safari does not offer; each says which.
