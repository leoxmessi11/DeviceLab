# DeviceLab: 5-Device Mobile Test Center, controlled by Claude

DeviceLab is an iPhone app (Swift + SwiftUI) for testing **websites you own or have permission to test** on five
emulated phones at once, from one dashboard, with Claude as an optional natural-language control layer.

| # | Device | Screen | CSS viewport | Default browser |
|---|--------|--------|--------------|-----------------|
| 1 | Apple iPhone 8 | 4.7" 750×1334, 326 ppi | 375×667 | Safari (iOS 16.7) |
| 2 | Samsung Galaxy S25 Ultra | 6.9" 1440×3120, 498 ppi | 384×832 (est.) | Samsung Internet (Android 15) |
| 3 | vivo X200 Pro | 6.78" 1260×2800, 452 ppi | 420×933 (est.) | Chrome (Android 15) |
| 4 | Google Pixel 9 Pro | 6.3" 1280×2856, 495 ppi | 427×952 (est.) | Chrome (Android 15) |
| 5 | Xiaomi 15 Ultra | 6.73" 1440×3200, 522 ppi | 411×914 (est.) | Chrome (Android 15) |

> **Emulated, not real phones.** Every device is a real, separate WebKit browser session on your iPhone with that
> phone's screen size, user agent, pixel ratio (as JavaScript sees it), network rules and a *simulated* location.
> Android profiles render with Apple WebKit, not Chrome's Blink engine (Apple requires iOS apps that browse the web to
> use WebKit). The app labels this everywhere. See [Docs/ARCHITECTURE.md](Docs/ARCHITECTURE.md).

## What it does

- **Dashboard**: total, active and inactive devices, open sessions, completed and failed tests, device distribution
  charts, 7-day testing activity, recent Claude commands, quick actions, and an "Ask Claude" box. Light and dark mode.
- **Devices**: searchable and filterable list (status, platform) with number, maker, model, screen, OS, browser,
  simulated location, status and last activity. Multi-select for bulk start, stop, location, network profile,
  testing profile and data deletion.
- **Interactive device screen**: phone-shaped frame at the device's real aspect ratio; address bar, tabs, back, forward,
  reload, stop, scrolling, tapping, typing and forms (it is a real browser); screenshots; screen recording (ReplayKit,
  with the iOS consent prompt); an inspector for JavaScript errors, network resources and activity; device settings.
  Page messages (`alert`, `confirm`, `prompt`) are shown to you. If nobody answers (for example during an automatic
  test), the app closes them by itself: a message is confirmed, a question is cancelled, and this is written in the
  device's activity list. Pop-up windows open as new tabs, and downloads are saved in the device's Downloads list.
- **Per-device settings**: OS version, browser profile or custom user agent, JavaScript on or off, start page,
  orientation, simulated location (country, region, city, time zone, language, locale, coordinates, 10 city presets;
  page scripts see dates and times in the simulated time zone),
  network profile (Standard, Block images, Block third-party, Offline; enforced by WebKit content rules), testing
  profile (Quick, Standard, Thorough) and an optional **network route**: your own HTTP or SOCKS5 proxy for that device,
  so websites see that proxy's IP address. If the proxy goes down, the device's traffic is blocked instead of using
  your real connection.
- **Real browser engine** (optional, per device): iOS only allows Apple's WebKit inside apps, so the built-in browser
  can't be real Chrome. A device can also drive a genuine browser that runs elsewhere, with the device's profile.
  Free way: on your laptop, download ChromeDriver from Google's "Chrome for Testing" page, run
  `chromedriver --port=9515 --allowed-ips=<iphone-ip>` (your iPhone's Wi-Fi address) and enter `http://<laptop-ip>:9515` in the device's settings
  (phone and laptop on the same Wi-Fi). This laptop setup was tested on a cloud Mac with the iPhone simulator, not yet on a real phone and Windows laptop. Android phones (Appium) and device services work with the custom kind.
- **Genuine browser control** (for a device's real browser): click by text or selector, fill in and send forms,
  tabs (new, switch, close), back, forward, reload, scroll, screenshots, the browser's own **network log** (every
  request with status, redirects, failures, size and time; from Chrome's DevTools record), console messages and
  page errors, and load timing. The dashboard's **Execution environments** card shows for every device what each
  place really is (emulated, genuine Chrome on a computer, virtual phone, physical phone) and connects or
  disconnects all genuine ones together. Claude uses the same controls (`real_browser`, and `engine: genuine` on
  `navigate` and `take_screenshots`). What was measured, and what needs hardware: [Docs/GENUINE_TRAFFIC.md](Docs/GENUINE_TRAFFIC.md).
- **Android phone with apps** (optional, per device): a genuine Android phone or Android emulator on your
  computer, remote-controlled through Appium over your Wi-Fi. Real apps run on it (Play Store, sign-ups, logins).
  On the iPhone you see its live screen and tap, swipe and type on it, use Back / Home / Recent apps, open apps,
  read the screen's text, and see what the phone reports about itself. The device's language and GPS position are
  applied on the phone (switch in settings); its model, Android version, network and sensors are the phone's own.
  Each device can have its own phone (by its `adb` serial). Setup for a beginner: [Docs/DEVICE_HOST.md](Docs/DEVICE_HOST.md).
  Tested with Appium 4.1.0 and Google's Android 14 emulator in the Android lab job.
- **Site-owner authorization**: authorized domains are either *declared* by you or *verified* by the site itself
  (a token file at `/.well-known/devicelab-verification.txt`). On a verified site you can switch on
  **owner-approved test mode**: the device's own user agent (if the owner's policy file allows it), the
  `X-DeviceLab-Test` header plus an optional firewall header, requests to other sites blocked, and the owner's
  rate limit. Tests and Claude keep a polite pace everywhere (120 page loads a minute per domain by default).
  Each device can send **Global Privacy Control**. On a linked phone, Claude taps and types only in Android's own
  screens, apps you list, or Chrome on an authorized site. Why, with sources: [Docs/AUTOMATED_TRAFFIC.md](Docs/AUTOMATED_TRAFFIC.md).
- **What websites see**: for each device, the configured value next to the value measured in the page, and whether
  it is sent with requests, read by scripts or seen by style sheets. iOS limits are labelled, not hidden.
- **Tests** (authorized domains only): page load and HTTP status, responsiveness (horizontal overflow, viewport tag),
  tap target size, small text, forms (unlabeled fields), navigation (same-site links checked), JavaScript errors,
  failed resources, performance timing (TTFB, DOM ready, load, bytes), slowest resources, screenshots, screenshot
  comparison against the previous run, cross-device comparison, and a **session isolation test**. Markdown reports
  you can share.
- **Claude control panel**: type commands such as "Run the homepage test on all 5 devices and compare them". Claude
  uses 18 real app tools (list devices, status, open device, start, stop or restart sessions, navigate, browser
  actions, configure, screenshots, compatibility test, isolation test, results, report, real browser, Android phone
  with apps, "what websites see" report, authorized domains). Each tool call and its real result is shown in the chat and the audit log. Errors
  are reported, and temporary failures are retried. The Stop button really stops a running command.
  Safety rules: text that comes from a web page is treated as data, never as instructions. Claude can only set a
  proxy, a real-browser or an Appium phone address that **you typed yourself** in your command, and it can never add authorized
  domains, delete data or read cookies.
- **Privacy & Settings**: explicit consent before anything is sent to Anthropic, API key in the Keychain, model and
  effort choice, on/off switches for what Claude may do, authorized domains, a live list of everything the app stores
  and sends, data retention (7 days to forever), per-device and full deletion, audit log with CSV export, in-app
  privacy policy. Settings, results, the audit log and commands are kept in one encrypted file (AES-256-GCM).
  Screenshots, reports, recordings and downloads are ordinary files protected by the iPhone's own file lock. None of
  it is included in iCloud or computer backups. Passwords inside web addresses are never written to logs or results.

Test traffic is always labelled: every request carries the user-agent tag
`DeviceLab-Test/1.0 (+automated-testing; emulated-device)`, and link checks also send `X-DeviceLab-Test: link-check`.

## Install on your iPhone (Windows laptop + WSL Ubuntu + xtool)

This app is for personal use on your own iPhone. It is not published on the App Store, and you don't need a paid
Apple Developer account. `Docs/APP_STORE_COMPLIANCE.md` is only for reference if you ever change your mind.


1. On Windows, open **PowerShell as administrator**, plug in the iPhone, then run:
   ```
   usbipd list
   usbipd attach --wsl --busid <BUSID of the iPhone>
   ```
2. In **Ubuntu (WSL)**:
   ```
   git clone https://github.com/leoxmessi11/DeviceLab
   cd DeviceLab
   xtool dev
   ```
3. On the iPhone: Settings → General → VPN & Device Management → trust your Apple ID. Also turn on
   Settings → Privacy & Security → Developer Mode if asked.
4. Free Apple IDs: the app stops opening after 7 days. Run `xtool dev` again to refresh it.

xtool setup guide: https://xtool.sh/documentation/xtooldocs/installation-linux

Needs iOS 17 or later.

## First use

1. **Privacy tab → Authorized domains**: add a domain you own (for example `yoursite.com`) and tick the permission box.
2. **Devices** → tap a device → **Start session**. Browse, tap, type, take screenshots.
3. **Tests**: enter your page address, pick devices, **Run compatibility test**.
4. To use Claude: **Privacy → Claude** → read and allow data sharing → paste your Anthropic API key
   (from console.anthropic.com). Then use the **Claude** tab or the Ask Claude box.

## Project layout

```
Package.swift, xtool.yml, Info.plist      app package, bundle ID, Info.plist keys
Sources/DeviceLab/App                     app entry point and tab layout
Sources/DeviceLab/Models                  device catalog (specs, user agents), data models
Sources/DeviceLab/Services                device sessions, browser tabs, test runner, Claude controller + tools,
                                          encrypted storage, reports, screen recording, injected scripts
Sources/DeviceLab/Views                   dashboard, devices, device screen, settings, Claude, tests, privacy
Sources/DeviceLab/Resources               PrivacyInfo.xcprivacy (privacy manifest)
Tests/WebScripts                          browser tests for the injected JavaScript
Tests/DeviceLabTests, Tests/HostApp       full-app QA suite, run inside the app on an iPhone simulator
Tests/Fixture                             the test website the QA suite visits
Tests/JS/dates                            checks the simulated time zone against the real one (Node)
Tests/AndroidLab                          real-browser checks against desktop Chrome, Android emulators, Safari
Tests/Bridge, Tests/Report                tests of the bridge program and of the report maker (Python)
Host/devicelab_bridge.py, Host/TouchAgent the bridge for your computer; Apple XCUITest agent for real finger input
.github/workflows/qa.yml                  runs the QA suite on a GitHub cloud Mac (pushes to main)
.github/workflows/android.yml             Linux job: Swift syntax check + the real-browser checks
Docs/                                     architecture, App Store compliance report, test record
```

## Documentation

- [Docs/NATIVE_LAB.md](Docs/NATIVE_LAB.md): the five-device Android lab: a native Android test app, five genuine Android emulators (Samsung, Pixel, Xiaomi, vivo, configurable profiles) on five machines at once, the test website and the dashboard
- [Docs/NATIVE_ACCEPTANCE.md](Docs/NATIVE_ACCEPTANCE.md): the five-device acceptance table with every check and its evidence (made from the saved results)
- [Docs/INVENTORY.md](Docs/INVENTORY.md): what websites and apps can observe about a visitor, and where the lab measures it
- [Docs/APP_TELEMETRY.md](Docs/APP_TELEMETRY.md): what Android apps can read (free, ask first, special, blocked) and what the lab measured
- [Docs/INTERACTION_RESEARCH.md](Docs/INTERACTION_RESEARCH.md): how the touch research tells real people, scripts, simulated events and replays apart
- [Docs/BEHAVIOUR_REPORT.md](Docs/BEHAVIOUR_REPORT.md): the latest behaviour analysis (human sessions plus every automated run, each labelled)
- [Docs/TOUCH_QA.md](Docs/TOUCH_QA.md): touchscreen tests on the five phones (taps, holds, scrolling, swipes, typing, navigation, rotation, two-finger pinch and turn, path fidelity), how each touch is labelled, and the pass rules
- [Docs/SECURITY_AUDIT.md](Docs/SECURITY_AUDIT.md): security, anti-bot compatibility and platform-protection audit: what was tested (and what was not), every finding with severity, cause and fix, the fling study, remaining risks
- [Docs/TOUCH_COMPARE.md](Docs/TOUCH_COMPARE.md): recorded people and generated input measured side by side (measurements only; nothing feeds back into the generator)
- [Docs/AUTOMATED_TRAFFIC.md](Docs/AUTOMATED_TRAFFIC.md): what automated traffic is legitimate, what needs the owner's permission, what is left out, and why
- [Docs/GENUINE_TRAFFIC.md](Docs/GENUINE_TRAFFIC.md): emulated browser, genuine browser, physical phone: what each is, what was measured, what needs hardware
- [Docs/ACCEPTANCE.md](Docs/ACCEPTANCE.md): the final acceptance test, requirement by requirement (PASS, PARTIAL, FAIL, with evidence)
- [Docs/DEVICE_IDENTITY.md](Docs/DEVICE_IDENTITY.md): device identity simulation: phone profiles, what is simulated, what is not, where it is allowed, and how to move to real Android
- [Docs/BRIDGE.md](Docs/BRIDGE.md): the bridge program for real phones, emulators and the iOS Simulator on your computer: setup, step by step
- [Docs/SAFARI_INSPECTION.md](Docs/SAFARI_INSPECTION.md): what Safari really shows of network, console and errors, what it does not, and the recording proxy that fills in status codes for http pages
- [Docs/QA_RESULTS.md](Docs/QA_RESULTS.md): every test result (PASS, PARTLY, BLOCKED, FAIL, NOT TESTED) with its evidence, made from the saved result files
- [Docs/DEVICE_HOST.md](Docs/DEVICE_HOST.md): setting up real Android phones, real Chrome and real Safari on your computer
- [Docs/ARCHITECTURE.md](Docs/ARCHITECTURE.md): design, why native iOS, data flow, limits and scaling
- [Docs/APP_STORE_COMPLIANCE.md](Docs/APP_STORE_COMPLIANCE.md): optional, only needed for an App Store release
- [Docs/QA_REPORT.md](Docs/QA_REPORT.md): full QA results, bugs fixed, performance, and the 15 QA answers
- [Docs/TESTING.md](Docs/TESTING.md): what was tested and how, and the on-device test checklist
