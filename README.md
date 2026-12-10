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
- **Per-device settings**: OS version, browser profile or custom user agent, JavaScript on or off, start page,
  orientation, simulated location (country, region, city, time zone, language, locale, coordinates, 10 city presets),
  network profile (Standard, Block images, Block third-party, Offline; enforced by WebKit content rules), testing
  profile (Quick, Standard, Thorough) and an optional **network route**: your own HTTP or SOCKS5 proxy for that device,
  so websites see that proxy's IP address. If the proxy goes down, the device's traffic is blocked instead of using
  your real connection.
- **Real browser engine** (optional, per device): iOS only allows Apple's WebKit inside apps, so the built-in browser
  can't be real Chrome. A device can also drive a genuine browser that runs elsewhere, with the device's profile.
  Free way: on your laptop, download ChromeDriver from Google's "Chrome for Testing" page, run
  `chromedriver --port=9515 --allowed-ips=<iphone-ip>` (your iPhone's Wi-Fi address) and enter `http://<laptop-ip>:9515` in the device's settings
  (phone and laptop on the same Wi-Fi). This laptop setup was tested on a cloud Mac with the iPhone simulator, not yet on a real phone and Windows laptop. Android phones (Appium) and device services work with the custom kind.
- **What websites see**: for each device, the configured value next to the value measured in the page, and whether
  it is sent with requests, read by scripts or seen by style sheets. iOS limits are labelled, not hidden.
- **Tests** (authorized domains only): page load and HTTP status, responsiveness (horizontal overflow, viewport tag),
  tap target size, small text, forms (unlabeled fields), navigation (same-site links checked), JavaScript errors,
  failed resources, performance timing (TTFB, DOM ready, load, bytes), slowest resources, screenshots, screenshot
  comparison against the previous run, cross-device comparison, and a **session isolation test**. Markdown reports
  you can share.
- **Claude control panel**: type commands such as "Run the homepage test on all 5 devices and compare them". Claude
  uses 14 real app tools (list devices, status, open device, start or stop sessions, navigate, browser actions,
  configure, screenshots, compatibility test, isolation test, results, report, authorized domains). Each tool call
  and its real result is shown in the chat and the audit log. Errors are reported, and temporary failures are retried.
- **Privacy & Settings**: explicit consent before anything is sent to Anthropic, API key in the Keychain, model and
  effort choice, on/off switches for what Claude may do, authorized domains, a live list of everything the app stores
  and sends, data retention (7 days to forever), per-device and full deletion, audit log with CSV export, in-app
  privacy policy.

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
.github/workflows/qa.yml                  runs the QA suite on a GitHub cloud Mac on every push
Docs/                                     architecture, App Store compliance report, test record
```

## Documentation

- [Docs/ARCHITECTURE.md](Docs/ARCHITECTURE.md): design, why native iOS, data flow, limits and scaling
- [Docs/APP_STORE_COMPLIANCE.md](Docs/APP_STORE_COMPLIANCE.md): optional, only needed for an App Store release
- [Docs/QA_REPORT.md](Docs/QA_REPORT.md): full QA results, bugs fixed, performance, and the 15 QA answers
- [Docs/TESTING.md](Docs/TESTING.md): what was tested and how, and the on-device test checklist
