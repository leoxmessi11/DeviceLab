# Testing record

## Done in the cloud build environment (results are real)

The cloud machine has **no Swift compiler and no Apple SDK**, and no iPhone, so the Swift app could not be built or
run there. What could be checked was checked:

| Check | How | Result |
|---|---|---|
| Injected JavaScript: pixel ratio and screen size shim | `Tests/WebScripts` in headless Chromium (Playwright) | Pass |
| Simulated location: language(s), geolocation, `Intl` time zone, `getTimezoneOffset` (Tokyo = −540), `toLocaleString`, `__deviceLab` flag | same | Pass (8 checks) |
| Error capture: JS errors, `console.error`, unhandled rejections | same | Pass (3 checks) |
| Metrics: title, horizontal overflow, missing viewport tag, small tap targets, small text, forms and unlabeled fields, same-site links with hashes removed, timing numbers | same | Pass (8 checks) |
| Network inspector script | same | Pass |
| **Total** | `node run.js` | **20 of 20 passed** |
| Info.plist and PrivacyInfo.xcprivacy are valid property lists | Python `plistlib` | Pass |
| Network-profile content rules are valid JSON | Python `json` | Pass |
| All Swift files have matched brackets and closed strings | custom checker | Pass (4,271 lines) |

Not done yet (needs your laptop and iPhone): **compiling the Swift code, running the app, live Claude calls, and
App Store submission.** The code was written carefully against the iOS 17 APIs and reviewed by hand, but it has
**never been compiled**, so expect to fix a few compiler messages on the first build. Paste them into a new chat
and they can be fixed quickly.

Rerun the script tests any time:

```
cd Tests/WebScripts
python3 extract.py
node run.js
```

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

**Settings and location**
- [ ] Change Device 2 to Tokyo, Save → running session restarts; a page showing `navigator.language`,
      `Intl.DateTimeFormat().resolvedOptions().timeZone` and geolocation shows ja-JP, Asia/Tokyo and the Tokyo
      coordinates; the badge says "Simulated: Tokyo"
- [ ] Network profile "Offline" → pages fail with "blocked by this device's network profile"
- [ ] "Block images" → images missing, page text loads
- [ ] JavaScript off → page scripts don't run
- [ ] Bulk: select 3 devices → set location → all three change; bulk start and stop work

**Isolation and privacy**
- [ ] Log in to a test site on Device 1 → Device 2 is not logged in
- [ ] Run session isolation test → "All 5 environments are isolated"
- [ ] Delete Device 1 website data → Device 1 logged out, Device 2 unchanged
- [ ] Privacy screen counts change after tests; data retention setting saves
- [ ] "Delete everything and reset" clears tests, logs, key and website data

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
- [ ] Audit log shows each action marked You or Claude; Export CSV works

**Look and feel**
- [ ] Light and dark mode (Privacy → Appearance)
- [ ] iPhone SE-size and Pro Max-size screens, plus iPad: nothing cut off
- [ ] VoiceOver reads status pills and buttons
