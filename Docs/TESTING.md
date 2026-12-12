# Testing record

## Automated tests (results are real)

1. **The full app, on an iPhone simulator.** `.github/workflows/qa.yml` runs on a GitHub cloud Mac on every push to `main`.
   It builds the app, opens it on an iPhone simulator, and runs `Tests/DeviceLabTests` inside the running app
   against the test website `Tests/Fixture/server.py`. The results go to the `ci-results` branch.
   Latest (run 48897264510): **25 of 25 test groups passed; 493 PASS, 10 PARTLY, 9 BLOCKED, 1 NOT TESTED, 0 FAIL**.
   Group 23 checks Claude's streaming, errors and key handling against a stand-in; group 24 checks the Safari
   inspection code and the report rules. The live Anthropic API check ran against the real service with the
   repository secret `ANTHROPIC_API_KEY`: 7 of 7 PASS. The full list is in [QA_RESULTS.md](QA_RESULTS.md); the story is in [QA_REPORT.md](QA_REPORT.md).
2. **The injected JavaScript, in Chromium.** `Tests/WebScripts`: 32 of 32 checks pass.
3. **Real Android and real Chrome.** `.github/workflows/android.yml` (Linux): Swift syntax check of every file, the
   app's real-browser code against desktop Chrome (61 of 61 PASS, with five browsers at once) and against genuine Chrome on Google's Android
   Emulator, Android 14 (63 PASS, 0 FAIL, 4 BLOCKED: a virtual phone is not the real handset), and the whole
   Android phone with its apps through Appium 4.1.0 (18 of 18 PASS). The Mac job runs the same lab against genuine
   Safari with Apple's safaridriver (numbers in point 4). Results go to the
   `ci-results-android` branch.
4. **Safari, native touch and the bridge on the Mac** (same `qa.yml` run): Safari on the Mac 36 PASS, 4 PARTLY,
   5 BLOCKED; Safari on the iOS Simulator 38 PASS, 4 PARTLY, 4 BLOCKED; real finger input through the bridge and
   Apple's XCUITest 18 PASS, 2 BLOCKED, 1 NOT TESTED.
5. **The bridge's own tests.** `python3 -m unittest Tests/Bridge/test_bridge.py`: 59 of 59 here (fake adb, fake drivers, a fake website for the recording proxy). The Mac and Linux CI runs run them again; their counts are in the results branches.
6. **Several Android emulators through the bridge** (`android.yml`, job "fleet", run 48891731117): 4 ran together
   on a machine with 4 cores and 16 GB; 14 PASS, 1 BLOCKED (they are not handsets), 1 NOT TESTED, 0 FAIL.
7. **The report maker.** `python3 Tests/Report/test_report.py`: 5 of 5. `python3 Tests/Report/make_report.py`
   rebuilds `Docs/QA_RESULTS.md` from `Docs/qa/`.
8. **Dates in the simulated time zone.** `node Tests/JS/dates/run.mjs`: 781,128 of 781,128 results equal.

   ```
   cd Tests/WebScripts && python3 extract.py && node run.js
   ```

The QA report has every bug found and fixed, the performance numbers, and answers to the 15 QA questions.
Private repos: GitHub counts each macOS minute as 10 of your free Actions minutes. One run takes about 5 minutes.

Not tested automatically: choosing a file in the iOS file picker
(needs a person), and running on your real iPhone.

## On-device test checklist (run after `xtool dev`)

Tick each item. Each one maps to a requirement in the brief.

**Devices and sessions**
- [ ] Devices tab shows 5 devices with number, maker, model, screen, OS, browser, location, status, last activity
- [ ] Search ("pixel", "Tokyo") and the Status and Platform filters work
- [ ] Device 1: Start session → status turns Active on the Devices tab and the Dashboard counts change
- [ ] Each device shows a different frame size and aspect (iPhone 8 has a home button)
- [ ] Open https://www.whatismybrowser.com/detect/what-is-my-user-agent on each device → user agent matches the
      profile and ends with `DeviceLab-Test/1.0`
- [ ] Address bar, back, forward, reload, stop, new tab, close tab, tap, scroll, type in a form all work
- [ ] Screenshot → preview opens → Share works
- [ ] Record → iOS asks for permission → Stop → "Share recording" appears
- [ ] Inspector shows JS errors, network resources and activity
- [ ] Stop session → status Inactive, counts update
- [ ] A page that shows a message (`alert`) → you see it and can close it; a page that opens a new window → it
      appears as a new tab; a download link → the file appears in the device's Downloads list

**Settings and location**
- [ ] Change Device 2 to Tokyo, Save → running session restarts; a page showing `navigator.language`,
      `Intl.DateTimeFormat().resolvedOptions().timeZone` and geolocation shows ja-JP, Asia/Tokyo and the Tokyo
      coordinates; the badge says "Simulated: Tokyo"
- [ ] Network profile "Offline" → pages fail with "blocked by this device's network profile"
- [ ] "Block images" → images missing, page text loads
- [ ] JavaScript off → page scripts don't run
- [ ] Bulk: select 3 devices → set location → all three change; bulk start and stop work

**Android phones with apps** (needs your computer set up as in [DEVICE_HOST.md](DEVICE_HOST.md))
- [ ] Device 4 settings → "Android phone with apps" → Appium address and serial → Save → ⋯ → Android phone with apps → Connect
      → iOS asks for local network access → Allow → the phone's screen appears, "What this phone reports" is filled in
- [ ] Tap an app icon on the picture → the app opens on the phone; drag up → the phone scrolls; Back / Home / Recents work
- [ ] Apps → Play Store → install an app, open it, make an account → it stays after Disconnect and Connect
- [ ] Type in the "Type with the phone's keyboard" field → text appears in the phone's focused field
- [ ] Text button (lines icon) → the phone's screen text is listed; tapping a line taps it on the phone
- [ ] Ask Claude: "On device 4 open Settings and read me the first five items" → it uses the phone tool and answers
- [ ] Link devices 2, 3 and 5 to other emulators (other serials) → each shows its own phone

**Isolation and privacy**
- [ ] Log in to a test site on Device 1 → Device 2 is not logged in
- [ ] Run session isolation test → "All 5 environments are isolated"
- [ ] Delete Device 1 website data → Device 1 logged out, Device 2 unchanged
- [ ] Privacy screen counts change after tests; data retention setting saves
- [ ] "Delete everything and reset" clears tests, logs, key and website data
- [ ] Swipe a test run away in Tests → its screenshots are deleted too (Privacy screen file count goes down)

**Tests**
- [ ] Testing a domain that isn't authorized is refused with a clear message
- [ ] Authorize your domain → run the compatibility test on all 5 → progress per device → run appears with verdicts
- [ ] Run again → "vs previous" screenshot difference appears
- [ ] Turn Wi-Fi off and run → devices fail with a clear loading error (with one retry)
- [ ] Create report → Share the .md file

**Claude**
- [ ] Before consent: sending a command shows the consent message
- [ ] After consent and key: "Show me which devices are currently active" → list_devices step shown with a real answer
- [ ] "Open device 2" → the app switches to Device 2
- [ ] "Start sessions on devices 3 and 4 and open <your site>" → steps shown, devices load the page
- [ ] "Set device 1's location to London" → setting changes on the device
- [ ] "Run the compatibility test on all 5 devices and compare them" → test runs, Claude summarises real numbers
- [ ] "Generate a report" → report file appears in Tests
- [ ] Turn off "Run tests" permission → Claude reports it is not allowed
- [ ] Wrong API key → clear 401 message; Stop button cancels a running command
- [ ] "Use the proxy 10.0.0.5 port 8080 on device 2" → accepted, because you typed the address yourself
- [ ] While a long test or Claude command runs, the iPhone screen stays on
- [ ] Audit log shows each action marked You or Claude; Export CSV works

**Look and feel**
- [ ] Light and dark mode (Privacy → Appearance)
- [ ] iPhone SE-size and Pro Max-size screens, plus iPad: nothing cut off
- [ ] VoiceOver reads status pills and buttons
