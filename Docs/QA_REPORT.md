# QA report: DeviceLab

Date: 10 December 2026. Tested code: commit `1f3a6b0` (branch `main`).

## How it was tested

- The real app was built with Xcode 16 on a GitHub cloud Mac and run on an **iPhone simulator**.
  The tests run **inside the running app** (`Tests/HostApp`), with its real windows, WebKit and Keychain.
- The devices visited a small test website (`Tests/Fixture/server.py`). That site records everything a website
  can see, and it has test accounts, forms, links, downloads and uploads.
- The workflow is `.github/workflows/qa.yml`. It runs on every push and publishes the results to the `ci-results`
  branch. A copy of the final results is in `Docs/qa/`:
  - `qa-report.json`: every check with its evidence.
  - `detection-report.json`: what the website saw from each device.
  - Screenshots.
- The JavaScript checks (`Tests/WebScripts`, 32 checks) also pass in Chromium.

**Final run:** 14 of 14 test groups passed (0 test failures). 319 checks:

| Result | Count |
|---|---|
| PASS | 300 |
| PLATFORM LIMITATION | 9 (verified not working in the built-in browser; iOS prevents it) |
| BLOCKED | 8 (need your API key, a person, a real iPhone, or a real Android device) |
| NOT APPLICABLE | 2 |
| FAIL | 0 |

## The 9 earlier failures

Nothing was renamed to make it pass. Each check still runs unchanged in the built-in browser and still does not
work there. That result is now recorded as PLATFORM LIMITATION, because iOS itself prevents it. The **same check**
was then run in a genuine Chrome (version 158, on the test Mac), driven by the app's new real-browser feature.

| # | Check | Devices | Built-in browser (Apple WebKit) | Real browser (genuine Chrome) |
|---|---|---|---|---|
| 1–4 | Language sent with images and style sheets | 2, 3, 4, 5 | PLATFORM LIMITATION: sent the iPhone's `en-US` | **PASS**: sent `en-AU`, `hi-IN`, `de-DE`, `ja-JP` as configured |
| 5–8 | Browser engine signals match the Chrome profile | 2, 3, 4, 5 | PLATFORM LIMITATION: no `window.chrome`, Apple GPU | **PASS**: `window.chrome` present, `userAgentData` = Android. These are Chrome's own signals, not imitations |
| 9 | Style sheets see the profile's pixel density | 1 | PLATFORM LIMITATION: saw the real 3x screen, profile is 2x | **PASS**: style sheets saw 2x |

Why the built-in browser can't do it:
- **Language:** iOS adds the language to image and style-sheet requests itself, from the iPhone's settings. Apps
  get no per-device setting. DeviceLab already sets it everywhere iOS allows: page loads, links, redirects, scripts.
- **Engine:** Apple requires every iPhone app to use WebKit. Imitating Chrome's signals would be deception, so
  DeviceLab doesn't.
- **Density:** style sheets use the density of the screen the page is drawn on. iOS has no setting for it.

What is still open, and why (BLOCKED, not passed):
- **A genuine Android phone** (devices 2–5). The test used real Chrome in phone mode on a Mac: a real Blink
  engine, but not Android hardware. A real phone needs your own Android device (with Appium) or a device service.
- **Genuine Safari on a real iPhone 8** (device 1). Chrome shows the 2x density correctly but is not Safari.

New "What websites see" screen: for each device it shows the configured value next to the value measured in the
page, how it is sent (requests, scripts, style sheets), and whether it matches or is a platform limitation.

## Bugs found and fixed during QA

| # | Bug | Fix | Re-test |
|---|---|---|---|
| 1 | Vivo, Pixel and Xiaomi sent the **same** user agent (Chrome's reduced "Android 10; K"), so a website could not tell them apart | Each device's test tag now includes its number and model | 5 different user agents: PASS |
| 2 | The first test run had no on-screen window, so **every screenshot was blank**. Its "screens OK" result was wrong and was withdrawn | Tests now run inside the real app. Blank screenshots count as FAIL | 12 of 12 app screens and 5 of 5 device screenshots show real content |
| 3 | After Claude refused a request, an empty reply stayed in the chat history and could break the next request | It is removed when the history is rolled back | "Refusal reported, history rolled back": PASS |
| 4 | A compatibility test sometimes saved an **empty page title**, which caused a false "different titles" note | The title is read again after the page settles | 5 of 5 devices report "Links": PASS |
| 5 | Downloads were not supported | WebKit download support, plus a Downloads list in the device inspector | Download test: PASS |
| 6 | A website asking for the camera or microphone could make iOS close the app | Added the camera and microphone usage notes. iOS now asks you instead | Info.plist valid |
| 7 | There was no "restart device" command for Claude | Added the `restart_sessions` tool | "Restart device 3": PASS |
| 8 | The simulated time zone was ignored by `getHours()` and `Date.toString()`. Android profiles also reported an iPhone platform | Fixed in the injected script | JavaScript checks: PASS |
| 9 | Every device used the iPhone's own IP address, with no way to change it | New per-device **network route**: an HTTP or SOCKS5 proxy for each device (device settings, or Claude). Passwords can only be typed in settings and are stored encrypted | Website saw a different IP for device 4 (HTTP proxy), device 5 (SOCKS5) and device 1 (proxy with password); device 3 stayed direct: PASS |
| 10 | If a device's proxy was down, its traffic could have gone out over your real connection | The app checks the proxy at start and every 5 seconds. While it can't be reached, **all of that device's traffic is blocked** and a red warning is shown | Dead proxy: the website got no request at all, from the app or the address bar: PASS |
| 11 | The `Accept-Language` header always used the iPhone's language | Page loads, links, redirects and page script requests (`fetch`, XHR) now send the simulated language | 4 checks per device: PASS |
| 12 | CSS screen-density checks in page scripts (`matchMedia`) saw the real screen | They now answer for the device's own pixel ratio | JavaScript check: PASS |
| 13 | Web addresses sent to Claude had escaped slashes (`\/`) | Fixed in the JSON encoder | PASS |
| 14 | Android profiles could only ever run in Apple's engine; engine, sub-resource language and style-sheet density could not be right | New **real browser engine**: each device can drive a genuine remote browser (Chrome with ChromeDriver, Appium, or a device service) with its profile: live picture with tap and typing, Claude tool, results in tests and reports | 5 of 5 devices: PASS in real Chrome |
| 15 | The app did not show which values are really sent and which are only simulated | New **What websites see** report, measured in the page, also available to Claude | PASS |
| 16 | Problems in the test setup itself: the back-button and scroll tests checked too early, the route test counted a third-party image as proxied, the cloud machine's own curl request was counted as device traffic, and the test image was corrupt | Fixed in the tests | PASS |

## Measured performance (iPhone simulator)

| What | Result |
|---|---|
| Start all 5 device sessions | 0.05 s |
| Load a page on all 5 devices at once | 1.5–2.0 s |
| Full 5-device compatibility test (load, measure, check links, screenshot) | 2.7 s |
| App memory with 5 devices × 3 tabs | about 91 MB (web pages run in separate WebKit processes) |
| App CPU time for the whole test sequence | 1.8 s over 8.0 s |
| Encrypted save and load of 200 test runs (1 MB) | 0.03 s and 0.04 s |
| 10 repeated five-device navigations | 10 of 10 succeeded |

## The 15 questions

**1. Is traffic from all five devices correctly generated and reported? — PASS**
All 257 requests the devices made carried the DeviceLab test tag, and 0 were untagged. Every device's page loads
were recorded with HTTP status and timing. Reports are built from those results.

**2. Does each device have independently configured information? — PASS**
5 different website data stores, user agents, screen sizes (375×667 to 427×952), pixel ratios and simulated
locations. Changing device 4 or device 5 did not change any other device.

**3. Are location and network configurations working correctly? — PASS**
- The website saw each device's simulated time zone, time offset, `navigator.language` and GPS coordinates.
- A location change made by Claude (device 5 to Tokyo) reached the page as `Asia/Tokyo`.
- All four network profiles work: block images, block third-party, offline, and back to normal.
- Turning JavaScript off stopped page scripts.
- **IP address per device:** a device with a proxy route showed the website the proxy's address. The website saw
  a different IP for device 4 (HTTP proxy), device 5 (SOCKS5 proxy) and device 1 (proxy with a password), while
  device 3 kept the direct address. Removing the route made device 4 direct again.
- **Fails closed:** with an unreachable proxy, device 2 sent nothing at all, so your real IP was not exposed.
- The app does not supply proxies. You add your own (one you run or rent). Without one, a device uses your phone's
  connection, and the app shows "direct" for it.
- NOT APPLICABLE: iOS sends traffic for the raw address `127.0.0.1` (the phone itself) without the proxy. That
  traffic never leaves the phone.

**4. Are all five environments independent? — PASS**
Each device stored its own cookie, localStorage, sessionStorage and IndexedDB value. Each device then saw only its
own values, and the website saw only that device's cookie. Deleting device 1's data left device 2 untouched.
Activity histories are separate, and accounts did not leak between devices.

**5. Does the website receive the expected device information? — PASS in a real browser. Built-in browser: 9 PLATFORM LIMITATIONS**
- **Matches the configuration:** user agent (in both the header and JavaScript), screen size, page width,
  pixel ratio, JavaScript language, time zone, time offset, coordinates, platform, the emulation flag, CSS density
  queries from scripts, and the `Accept-Language` header of page loads, links, redirects and `fetch`.
- **Does not match in the built-in browser** (iOS limits; all three match in the real browser, see the table above):
  - Images and style sheets are requested with the iPhone's own `Accept-Language` (4 devices). Form posts too.
  - Android profiles run on Apple's WebKit engine, and engine checks reveal it (no `window.chrome`, Apple GPU).
    This affects 4 devices.
  - Screen-density rules inside style sheets see the real screen. This affects the iPhone 8 profile.
- **Automation is detectable on purpose.** Every request carries "DeviceLab-Test" in the user agent, and pages can
  read `window.__deviceLab`. Clicks made by scripts are marked `isTrusted=false`. The app does not try to fool
  anti-bot systems.

**6. Are all screens genuinely interactive? — PASS**
- On each device, these worked: typing, choosing an option, ticking a box, sending a form, scrolling, tapping a
  link, back, forward, reload, new tab, close tab, pop-up links opening a new tab, page alerts, downloading and
  uploading.
- All 12 app screens drew real content in light and dark mode.
- BLOCKED: choosing a file in the iOS file picker needs a person, so it was not automated.

**7. Can ordinary mobile applications run in each environment? — NOT APPLICABLE (not possible by design)**
Each device is a browser environment inside one iPhone app, not a phone operating system. Android or iOS apps
cannot be installed or run in it.

**8. Can accounts be registered and used on supported services? — PASS (on the test service)**
- On all 5 devices, these worked on the test website: create an account, sign in, change a setting, sign out, and
  sign in again.
- No device was signed in as another device's user.
- Real third-party services were not tested. Only sites you own or may test are allowed.

**9. Can Claude control all five devices through commands? — PASS (tools and loop). Live Claude: BLOCKED**
- All your example commands worked through Claude's tools: open device 1 and 2, launch device 3, visit the test
  site on all 5, change device 4, move device 5 to Tokyo, screenshots of all 5, close device 2, restart device 3,
  and status of all.
- The full Claude loop was tested with scripted replies. That covered consent gating, two tool rounds, retrying
  an overloaded server (529), a rejected key (401), a refusal, and tool errors.
- BLOCKED: no Anthropic API key was available, so a live conversation with the real Claude was not run.

**10. Does every command work reliably? — PASS (BLOCKED for live Claude)**
- 10 of 10 repeated five-device commands succeeded.
- Wrong device numbers, unauthorized websites and switched-off permissions were refused with clear messages.

**11. Is simultaneous operation working? — PASS**
- Three overlapping commands all succeeded, and each device ended on the right page.
- All 5 devices loaded at once in about 2 s.
- The 5-device test ran in parallel in 2.8 s.

**12. Is everything private and secure? — PASS (one item BLOCKED)**
- The app's data file is encrypted: no readable text was found in it.
- The key is in the iPhone Keychain, and the encrypted data reloads correctly.
- Retention deletes old data, and "Delete all" removes results, screenshots and downloads.
- The audit log records whether you or Claude did each action.
- Claude can't be used until you agree, and the data sent to Claude is counted on the Privacy screen.
- BLOCKED: the simulator does not report iOS file protection. Check it on your iPhone.

**13. Does the application satisfy all applicable Apple requirements? — PASS for what applies to installing on your own phone. App Store review: NOT APPLICABLE**
- The privacy manifest and Info.plist are valid. Every permission has a reason, and there is no tracking.
- Web content uses Apple's WebKit, as rule 2.5.6 requires.
- Claude data sharing needs your consent, as rule 5.1.2(i) requires.
- You are not publishing to the App Store, so Apple has **not** reviewed or approved it. Nothing here claims it was.
- `Docs/APP_STORE_COMPLIANCE.md` lists what would still be needed if you ever submit: an icon, a privacy-policy
  web address, and a paid developer account.

**14. Is everything running smoothly? — PASS**
- See the performance table above.
- No crashes in any run, and all devices were still active after the load test.

**15. Is the application ready for deployment? — PASS on the simulator. Your iPhone: not yet verified**
- The code compiles, and the full test suite (14 groups) passes inside the real app.
- Still to do: install it on your iPhone with `xtool dev`, add your Anthropic key, and do one live Claude command.
  That needs your laptop and phone.
- With a free Apple account, the app stops working after 7 days. Run `xtool dev` again to renew it.
