# DeviceLab architecture

## 1. The key decision: a native iOS app, everything on the device

The brief suggested Next.js, PostgreSQL, Playwright, Docker and WebSockets. Those fit a web dashboard driving browsers
on a server, but the hard requirement here is **App Store distribution**. That changes the right design:

| Brief suggestion | Problem on the App Store | What DeviceLab uses instead |
|---|---|---|
| Next.js dashboard in a wrapper | Guideline 4.2: a wrapped website is a common rejection | Native SwiftUI app |
| Playwright + Chromium/Docker | Guideline 2.5.6: iOS apps that browse the web must use WebKit; 2.5.2: no downloading or running other engines | One `WKWebView` per tab, five isolated `WKWebsiteDataStore`s |
| PostgreSQL server | Needs a hosted backend, accounts and more personal data | Encrypted file on the phone (AES-256-GCM, key in Keychain) |
| WebSockets for live status | No server to push from | SwiftUI `ObservableObject` state; the UI updates the moment an event happens |
| Claude API on a server | A server would hold user data | The app calls the Claude Messages API directly with the user's own key |

Result: no DeviceLab server, no accounts, no analytics, and nothing leaves the phone except the web pages you load and,
only if you allow it, Claude requests.

## 2. Components

```
SwiftUI views ──▶ AppState (single source of truth, @MainActor)
                    ├─ AppData (configs, test runs, audit log, commands, domains, settings) ─▶ SecureStore (encrypted file)
                    ├─ DeviceRuntime ×5 (one per device)
                    │     ├─ WKWebsiteDataStore(forIdentifier: storeID)   ← separate cookies/storage/cache per device
                    │     ├─ WKContentRuleList (network profile)
                    │     └─ BrowserTab ×N (WKWebView, delegates, error capture, load-and-wait)
                    ├─ TestRunner (compatibility + isolation tests, screenshots, image diff, link checks)
                    └─ ClaudeController ─▶ api.anthropic.com/v1/messages
                          └─ ClaudeTools (18 tools → the same AppState operations the UI uses)
```

- **AppState** (`Services/AppState.swift`): all operations (start/stop session, navigate, configure, screenshot,
  delete data), the audit log, authorized domains and retention. The UI and Claude call the same functions, so Claude
  can't do anything the app doesn't really do, and every action is logged with who did it (You, Claude, System).
- **DeviceRuntime** (`Services/DeviceRuntime.swift`): a device's live state. Status values come only from real events:
  `Inactive` → `Starting` → `Active` → `Testing` (or `Error`). Starting a session opens a persistent data store
  identified by the device's `storeID` and compiles its network rules. Changing settings on a running device restarts
  it with the new user agent, scripts and rules, and reopens its pages.
- **BrowserTab** (`Services/BrowserTab.swift`): a real `WKWebView` sized to the device's CSS viewport. `load(_:timeout:)`
  waits for `didFinish`, a failure or a timeout, and marks network failures as *recoverable* so callers can retry.
  Pop-ups open as new tabs (the page that opened them keeps its link to the new window). Page `alert`, `confirm` and
  `prompt` dialogs are shown natively; if nobody answers (60 s while the device is on screen, 3 s when it is not, as
  in automatic tests) the app closes them itself (a message is confirmed, a question is cancelled) and logs that.
  Script calls made by the app have a time limit, so a page that hangs cannot freeze a test or Claude.
  Automatic redirects (HTTP or script) to a domain that is not authorized are stopped during tests and Claude actions.
- **Injected scripts** (`Services/WebScripts.swift`):
  - *Emulation shim*: `devicePixelRatio`, `screen.width/height`, and, when enabled, the **simulated** location:
    `navigator.geolocation`, `navigator.language(s)`, default `Intl.DateTimeFormat` time zone, and the whole `Date`
    object in that time zone (creating dates from parts or text, `getHours`, `setMonth`, `toString`, `toLocaleString`,
    `getTimezoneOffset`, daylight-saving changes). `Tests/JS/dates` compares it with the real time zone.
    It also sets `window.__deviceLab = {emulated: true, simulatedLocation: …}` so the page can tell.
  - *Error capture*: JavaScript errors, unhandled promise rejections, `console.error` and failed sub-resources.
  - *Metrics*: Navigation and Resource Timing, layout width versus viewport, viewport meta, small tap targets
    (<24 CSS px, WCAG 2.2), small text (<12 px), forms and unlabeled fields, same-site links.
- **Device screen** (`Views/Components.swift`): the web view keeps its emulated CSS size and is scaled with a transform
  to fit a phone-shaped frame, so the layout is exactly the device's width while it fits your screen. Web views not on
  screen are "parked" in a 1×1 view inside the window so they keep rendering and can be snapshotted during tests.
- **TestRunner** (`Services/TestRunner.swift`): runs devices in parallel; loads (one retry on temporary failures),
  waits for late resources, measures, screenshots, compares with the previous screenshot of the same URL on that
  device (grayscale grid difference), checks up to 0/5/15 same-site links (Quick/Standard/Thorough) with labelled
  requests, grades each device (Passed / Warnings / Failed), then writes cross-device notes (overflow, height range,
  device-only errors, different titles or redirects, load-time range).
- **Isolation test**: writes a unique cookie into each device's store and checks that each store sees only its own.
- **ClaudeController** (`Services/ClaudeController.swift`): a manual tool-use loop on the Messages API
  (`anthropic-version: 2026-10-21`, adaptive thinking, effort from settings, server-side refusal fallback).
  Each assistant turn is kept exactly as returned; all tool results go back in one message; up to 16 rounds; HTTP 408,
  429, 5xx and 529 are retried with backoff (honouring `retry-after`); clear messages for 400/401/403/404; a stop button;
  and the history is rolled back to a valid state after an error. Replies that were cut off (`max_tokens`), paused
  (`pause_turn`), refused or empty are handled without running half-written tool calls; a request the API rejects
  (400) clears the conversation memory so the next command starts clean. The default model is `claude-opus-5-5`
  (Sonnet 5.5 and Haiku 5.5 can be chosen). The API has no official Swift SDK, so the app uses HTTPS directly.
- **ClaudeTools** (`Services/ClaudeTools.swift`): every tool checks its permission switch and the authorized-domain
  list. Titles, page text and other website content are length-capped and marked as data. A proxy or real-browser
  address is accepted only if the user typed it in the current command; turning a proxy off is always allowed.
- **SecureStore** (`Services/SecureStore.swift`): `AppData` as JSON, sealed with AES-GCM (CryptoKit). The 256-bit key and
  the API key live in the Keychain with `AfterFirstUnlockThisDeviceOnly`. Files are written with `completeFileProtection`.
  The app's folder is excluded from iCloud and computer backups. If the saved file cannot be read (for example the
  key is missing), it is put aside as `state-unreadable-…` instead of being overwritten, and the app says so at start.
  Keychain items survive deleting the app, so the first start after a reinstall removes the old key and API key.

## 3. Privacy and security design

- Five separate, persistent `WKWebsiteDataStore`s: cookies, localStorage, IndexedDB, cache and service workers do not
  leak between devices (checked by the isolation test). Deleting one device's data does not touch the others.
- Encrypted app data (settings, results, audit log, commands), Keychain-only secrets, iOS file protection on
  screenshots, reports, recordings and downloads (these are ordinary files, not separately encrypted), no backups.
- Login details inside web addresses (`https://user:password@…`) are removed before anything is logged or saved.
- Claude: off until the user reads the disclosure and taps Allow (App Review Guideline 5.1.2(i)); per-capability
  permission switches; Claude cannot add authorized domains, delete data or read cookies.
- Automated actions are limited to user-authorized domains. Traffic is labelled. No bot-detection evasion.
- Retention: automatic deletion after 7/30/90/365 days, or keep until deleted. Full reset deletes everything.
- No third-party SDKs at all. Only Apple frameworks: SwiftUI, WebKit, CryptoKit, Security, Charts, ReplayKit.

## 3b. Two browsers per device

| | Built-in browser | Real browser (optional) |
|---|---|---|
| Runs | On the iPhone, in Apple WebKit | On another machine: Chrome with ChromeDriver, Appium with an Android phone or emulator, or a device service |
| Controlled by | WebKit APIs | The standard W3C WebDriver protocol (`Services/RealEngine.swift`) |
| Good for | Fast, interactive, private testing of layout and behaviour | Genuine engine results: Chrome's own signals, language on every request, true style-sheet density |
| Profile | Screen, user agent, language, time zone, coordinates, proxy, network rules | Screen, density, touch, user agent with test tag, client hints, language, time zone, coordinates (Chrome kind). A real device uses its own values |
| Honest about | Being WebKit: Chrome signals are never imitated | Running on a computer unless a real phone is connected; automation flag `navigator.webdriver` stays on |

`Services/SignalAudit.swift` measures in the page what a website can see, for either browser, and labels each
value: matches, differs, or platform limitation. It is the "What websites see" screen and Claude's `signal_report`.

## 3c. Android phones with apps (the device host)

```
iPhone (DeviceLab: dashboard, Claude)  ──Wi-Fi, W3C WebDriver──►  your computer: Appium 4.1.0 + UiAutomator2 driver
                                                                     ├─ emulator-5554  (device 2)  real Android, real apps
                                                                     ├─ emulator-5556  (device 3)
                                                                     └─ USB phone R5C… (device 4)  real hardware
```

- `Services/PhoneControl.swift` (`PhoneSession`, no UI code, also compiled on Linux by the Android lab job): starts an
  Appium session for one phone (`appium:udid` = its serial, `noReset` so apps and accounts stay), reads
  `mobile: deviceInfo`, applies the profile's language and region (`appium:language`/`appium:locale`, then checked
  against what the phone reports) and GPS position (`mobile: setGeolocation`), takes screenshots, taps and swipes with
  W3C touch actions, types with key actions, presses Back/Home/Recents/Enter, opens, closes and checks apps
  (`mobile: activateApp`/`terminateApp`/`isAppInstalled`/`getCurrentPackage`), opens links, and reads the screen from
  Android's accessibility tree (`GET /source`, parsed into texts with their positions) so text can be tapped by name.
- `Services/PhoneController.swift` keeps the picture and state for `Views/PhoneView.swift`; `AppState.phoneAction`
  writes every action to the audit log and reconnects once if the session ended; Claude's `phone` tool uses the same
  path. Changing a device's settings disconnects its phone, because it was set up with the old profile.
- Safety: an Appium address set by Claude must be one the user typed; Claude opens only authorized domains in the
  phone; a "Use linked Android phones" switch stops Claude's taps and typing; screen text is returned as untrusted data;
  the access key stays on the iPhone. Appium itself runs on the user's computer and only while they start it.

## 3d. Requirement by requirement: what is possible, and how

| Wanted | Built-in WebKit device | Real browser (ChromeDriver) | Android phone with apps (Appium) | What it needs | Hard limit |
|---|---|---|---|---|---|
| Five independent devices | Yes, five isolated WebKit data stores | One Chrome profile per device | One emulator or phone per device | Phones: a computer with ~3-4 GB of memory per emulator, or real phones on USB | iOS can't run Android inside an app (no virtualization API for apps) |
| Real apps, accounts | Websites only | Websites only | Yes, any app from its Play Store | Google sign-in on each phone | iPhone apps can't be remote-controlled the same way without a Mac (XCUITest) |
| Real engine / hardware | WebKit with the profile | Real Chrome (Blink) | Real Android, real Chrome, real hardware if a phone | Computer or phones | Apple requires WebKit for in-app browsing |
| Location | Simulated in the page | Chrome's geolocation override | Phone's test GPS position (mock location) | — | Never a verified physical location; it is labelled as a test position |
| Language, region | Page + most headers | All headers | Phone's system language | — | WebKit sends the iPhone's language on images/style sheets/forms |
| Time zone | Page scripts | Chrome override | Phone's own setting | Set by hand in phone settings | Appium can't change Android's zone without shell access, which is not enabled |
| IP address | Per-device proxy | Proxy of the computer | The phone's own network | A proxy/VPN on each phone for separate IPs | DeviceLab supplies no proxies |
| What sites see | "What websites see" report | Same, measured in Chrome | The phone's genuine values; "What this phone reports" | — | Automation is never hidden: WebKit pages carry the test tag, Chrome keeps `navigator.webdriver` |
| Claude control | 18 tools | `real_browser` tool | `phone` tool (read screen, tap, type, apps, keys) | Anthropic API key | Claude can't use sites that are not authorized, or addresses the user didn't type |
| Device clouds | — | Any WebDriver service | Any Appium service | An account with that service | Their terms apply |

## 4. Honest limits

| Area | Limit | Why |
|---|---|---|
| Rendering engine | All devices use WebKit | Required on iOS (Guideline 2.5.6). Blink/Gecko differences are not detected. |
| Pixel density | Rules inside style sheets see the iPhone's real density; JavaScript (`devicePixelRatio`, `matchMedia`) sees the emulated value | WKWebView can't change the backing scale per view. |
| Android viewports | Estimated from published resolution ÷ typical pixel ratio, marked "(est.)" | Makers don't publish CSS viewports; Android display-size settings change them. |
| Network | Rules can block images, third parties or everything. Each device can have its own HTTP or SOCKS5 proxy (its own IP address); while the proxy is unreachable that device's traffic is blocked. No speed throttling | iOS gives apps no throttling API. The app doesn't supply proxies: you add your own. iOS sends `127.0.0.1` traffic without the proxy (it never leaves the phone). |
| Network inspector | URLs, types, timing and sizes from Resource Timing; no headers or bodies | WebKit doesn't expose them to apps. |
| Screen recording | Records the DeviceLab screen (ReplayKit) | Captures the device screen you are looking at. |
| Background | Sessions pause when the app is in the background | iOS suspends apps; tests should run with the app open. |
| Language header | Page loads, links, redirects, `fetch` and XHR send the simulated `Accept-Language`. Images, style sheets and form posts still send the iPhone's own language | WebKit sets those headers itself; apps can't change them per web view. (Measured in QA.) |
| Engine checks | Android profiles have no `window.chrome` or `userAgentData`, and WebGL reports "Apple GPU" | They really run on WebKit. Faking these is not done, because that would be bot-detection evasion. |
| Native apps | The built-in devices can't install or run apps. A device can link a genuine Android phone or emulator (section 3c) where apps run; iPhone apps are not supported | Each built-in device is a browser environment. iOS gives apps no way to run Android, and remote-controlling iPhone apps needs a Mac with Xcode. |

## 5. Scaling and hardware

- Five devices: each running session uses a WebKit content process. Expect about 60–200 MB per active tab depending on
  the page. Five active devices fit comfortably on a phone with 4 GB RAM or more (iPhone 11 and later, all iPads with
  iOS 17). If iOS ends a content process, the tab reports it and reloads.
- More devices: `DeviceCatalog.specs` and `EnvironmentConfig.makeDefaults()` drive everything; the UI, tests and Claude
  tools read the list, apart from the tool schema's 1–5 limit and the "exactly five" wording. Adding a profile is a data change.
- Real-engine coverage: the cleanest extension is a separate, optional desktop "runner" (Playwright with Chromium and
  WebKit) that the app talks to over HTTPS on your own network. It is not included, because it would be a second,
  self-hosted product. The Claude tool layer is designed so a remote runner could be added as one more tool.
