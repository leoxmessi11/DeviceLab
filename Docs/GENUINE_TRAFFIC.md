# Genuine traffic: what is real, what was measured, what still needs hardware

Date: 11 December 2026. Tested code: commit `e0b333f`.

## Three different things

| | What it is | Where it runs | In DeviceLab |
|---|---|---|---|
| 1. Real requests from an **emulated** browser | Apple WebKit showing a device's profile | On your iPhone | The built-in browser of each device |
| 2. Real traffic from a **genuine browser** | A real Chrome or Safari installation | On a computer, an Android emulator or Apple's iOS Simulator | "Real browser" in the device settings |
| 3. Real traffic from a **physical phone** | The handset itself | The phone, linked by USB to a computer, or a real-device service | "Real browser" (custom kind) or "Android phone with apps" |

All three send real network requests. Only 2 and 3 use the genuine engine, and only 3 is the real hardware.
The app reads which one it is from the machine (adb serial, model, browser name) and shows it on the dashboard
(**Execution environments**) and to Claude. It never calls 1 or 2 a phone.

An iPhone app cannot contain Chrome, Android or a second phone. iOS allows only WebKit inside apps. So kinds 2
and 3 always run on another machine that DeviceLab remote-controls. Setup: [DEVICE_HOST.md](DEVICE_HOST.md).

## Results

YES = built and measured. PARTLY = built, with a stated limit. BLOCKED = needs hardware, a key or a Mac that the
test machines did not have.

| Requirement | Result | Evidence (from the test runs) |
|---|---|---|
| Requests come from an actual browser, not a copied user agent | **YES** | Chrome 158 on Linux and on a Mac, Chrome on Android 14, Safari 27.2 on macOS and Safari 26.2 on iOS. The test website recorded each request; the browser's own log lists the same requests ("not in the browser's log: none"). |
| Genuine engine | **YES** | Chrome reports Chromium Blink with its own client hints; Safari reports `AppleWebKit … Version/27.2 Safari`, vendor Apple, no `chrome` object. |
| Real operating-system and browser capabilities | **YES** for Android 14 (emulator) and iOS (simulator); **PARTLY** for the "Chrome with this device's profile" kind | Android Chrome: platform Android, mobile client hints, touch points, the emulator's own screen. The profile kind is real Chrome on a computer in phone mode: real engine, but the system is the computer's. The report says so ("Operating system: differs"). |
| Five independent environments at once | **YES** (five genuine Chrome browsers); **PARTLY** for phones | Five separate browser sessions open together on Linux and on a Mac, started with one button and by Claude. Android Chrome was checked for devices 2-5 one after another on one emulator, not on four emulators at once. |
| Separate cookies, storage, cache and sessions | **YES** | Each of the five wrote its own value to the same site and read back only its own: "D1: cookie five1, storage five1 … D5: cookie five5, storage five5". A second Safari session did not see the first one's cookie. |
| Network requests, redirects, failures and timings can be inspected | **YES** in Chrome; **PARTLY** in Safari | Chrome's DevTools log: redirect `302 → /net-test`, missing file `404`, failed request `net::ERR_UNSAFE_PORT`, script request `200 fetch`, time and size per request. Safari's driver has no such log: finished requests of the page only, no failures, no redirect hops, no console. |
| Console messages and page errors | **YES** in Chrome; **YES** in Safari on the iOS Simulator; **PARTLY** in Safari on a Mac | Chrome: `[severe] … "net-test console error"`. Simulator Safari 26.2: Safari's own event stream gives every console call and uncaught error. Mac Safari 27.2: the stream connects but sends nothing, so only errors after the page loaded are read. Details: [SAFARI_INSPECTION.md](SAFARI_INSPECTION.md). |
| Load timing measured by the browser | **YES** | For example Android Chrome: first byte 593 ms, load 14,552 ms; Safari on the simulator: first byte 19 ms, load 110 ms. |
| Open, navigate, back, forward, refresh, scroll | **YES** | Checked in Chrome (Linux, Android) and Safari (Mac, simulator): "the website received /page2 1 time(s) before and 2 after the refresh"; "the page is scrolled down by 600 points". |
| Tabs: create, switch, close | **YES** | "2 tabs, tab 2 in front" → switch → "1 tab left". The new tab keeps the device's identity and test tag (Chrome). |
| Click by text or selector | **YES**; on the iOS Simulator **YES** with real finger input (no driver session) and **PARTLY** inside a driver session | Real driver input in Chrome and Mac Safari. On the simulator the driver's tap produced no click, so inside a driver session the app clicks by a script and says so. Real taps, typing and swipes come from Apple's XCUITest through the bridge ([BRIDGE.md](BRIDGE.md)). |
| Type, fill in and submit forms | **YES**; **PARTLY** on the iOS Simulator (same reason) | Website received `name=Grace+android2ctl&email=grace%40example.com`. |
| Screenshots show the real environment | **YES** | PNG from each browser: five at once, Android Chrome, Safari on Mac and simulator (`Docs/qa/genuine/`). |
| Device identity and automation are stated honestly | **YES** | Every Chrome request carries `DeviceLab-Test/1.0`; `navigator.webdriver` is true everywhere. Safari does not let its driver add the tag (recorded as a platform limitation); Safari declares automation itself. Nothing hides automation. |
| Real Chrome on Android | **YES** on a genuine Android 14 system on Google's emulator | 63 checks pass. Physical handset: BLOCKED (below). |
| Real Safari | **YES** on a Mac and on Apple's iOS Simulator | 20 and 19 checks pass. Needs a Mac. Physical iPhone: BLOCKED (below). |
| Whole Android phone with apps (Appium) | **YES** on the emulator | 18 of 18 checks pass; the phone reports "virtual phone". |
| Claude controls all five genuine environments | **YES** through Claude's tools; real API **BLOCKED** | One `navigate` with `engine: genuine` opened the page in 5 of 5 browsers; screenshots from all five; network, console, timing, click, form and tabs on device 2. Claude is told each environment's kind. The live Anthropic API was not called: the test run has no API key (see below). |
| Claude stays on authorized sites in the real browser | **YES** | On a site that is not authorized: "Claude does not click or type there"; the page stayed untouched. |
| Physical iPhone 8, Galaxy S25 Ultra, Vivo X200 Pro, Pixel 9 Pro, Xiaomi 15 Ultra | **BLOCKED** | No handset can be plugged into a cloud test machine. The app supports them (one adb serial per device; iPhone through safaridriver on a Mac). Closest tested: genuine Android on the emulator, genuine iOS Safari on the simulator. |
| Fingerprint spoofing, hiding automation, getting past bot detection | **NO, on purpose** | Left out by the project's rules. For sites that block test traffic, use site-owner permission: [AUTOMATED_TRAFFIC.md](AUTOMATED_TRAFFIC.md). |

Numbers of the latest runs (11 December 2026): the app on the iPhone simulator, 25 of 25 test groups, 486 PASS,
10 PARTLY, 10 BLOCKED, 1 NOT TESTED, 0 FAIL. Linux lab: desktop Chrome 61 of 61, Android Chrome 63 PASS and
4 BLOCKED (virtual phone is not the handset), Android phone 18 of 18. Mac lab: Safari on the Mac 36 PASS, 4 PARTLY,
5 BLOCKED; Safari on the iOS Simulator 38 PASS, 4 PARTLY, 4 BLOCKED; real finger input on the simulator 18 PASS.
Several Android emulators through the bridge: 4 at once, 14 PASS, 0 FAIL.
All results in one list: [QA_RESULTS.md](QA_RESULTS.md).
Every check with its evidence: `Docs/qa/qa-report.json` (areas "Five genuine environments", "Real engine") and
`Docs/qa/genuine/*.json`.

## The five devices, one by one

| Device | Closest genuine environment that was tested | What is still missing |
|---|---|---|
| 1. iPhone 8 | Genuine Safari 26.2 on Apple's iOS Simulator (a newer virtual iPhone) | An iPhone 8 itself. Apple's simulator no longer offers the iPhone 8 or its iOS 16. |
| 2. Samsung Galaxy S25 Ultra | Genuine Chrome on Android 14 (Google's emulator); genuine Chrome with the S25 profile | The handset, with Samsung's own system and Samsung Internet |
| 3. Vivo X200 Pro | Same | The handset (OriginOS / Funtouch OS) |
| 4. Google Pixel 9 Pro | Same. Google's emulator image is the closest match to a Pixel | The handset |
| 5. Xiaomi 15 Ultra | Same | The handset (HyperOS) |

With the real phones: plug them into your computer by USB, switch on USB debugging, start the bridge
([BRIDGE.md](BRIDGE.md)) and link each device to its phone in the app. The app then reports "physical phone" for them, read from the phone itself.

## Real Claude API

The app talks to the real Anthropic Messages API. Most automatic tests use a stand-in for it, which proves the
loop, the tools and the safety rules. The live check (`test22_RealClaudeAPI`) runs when the repository has the
secret `ANTHROPIC_API_KEY`. It ran in run 48897264510 and passed 7 of 7: a real command, a real tool call that
started device 5, a streamed final answer, the key test, a wrong key refused, and the key shown nowhere.

To set it up: create a key in the Claude Console (console.anthropic.com → API keys). Then GitHub → your DeviceLab
repository → Settings → Secrets and variables → Actions → New repository secret → name `ANTHROPIC_API_KEY`. In the
app: Privacy & Settings → Claude API key, then "Test the key". Never paste the key into code or a chat.
