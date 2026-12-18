# Security, anti-bot compatibility and platform-protection audit

Date: 17 December 2026. Scope: the whole DeviceLab project (Android probe app, iOS app, host bridge, touch agent, the lab's
own test website, the five-phone lab scripts, the dashboard, and the CI workflows).

## Read this first

- **This lab is detectable as automation, on purpose, and this audit did not change that.** It does not hide what it is. No
  claim is made that it is undetectable or that it can get past any website's security. It cannot, and it does not try.
- **No real platform was tested.** The automated phones were *not* pointed at YouTube, Beehiiv, Google, Instagram, TikTok,
  Facebook, Reddit or X. Doing that would mean probing their anti-abuse systems, and several of them forbid automated access in
  their terms. Every one of those platforms is **NOT TESTED** in this report. The only request sent to them was for their public
  `robots.txt` file, which is the file they publish for automated visitors.
- **All five phones are Android emulators on GitHub's servers.** They are not physical phones. "Samsung", "Pixel", "Xiaomi",
  "Vivo" and "Device 5" are screen, language and time-zone profiles on the same Google emulator image. A pass here is a pass on an
  emulator against the lab's own test site, not proof of real-world compatibility.
- CAPTCHAs, sign-in walls, firewalls and rate limits were **not circumvented**. The lab was tested for the opposite: that it
  waits when told to wait and stops when told to stop.

## 1. What was actually tested

| Thing | How | Where |
|---|---|---|
| Code security review | Independent read of every component (31 findings), each one I fixed was first reproduced | Local |
| The lab's own test website | 13 automated attack / misuse tests (`Tests/Audit/test_fixture_security.py`) | Local and CI |
| Android probe app | New CI check: another app tries to redirect the app's reports and network test | 5 emulators |
| Behaviour at protection mechanisms | 6 new checks against *pretend* protection pages on the lab's own site | 5 emulators, real Chrome 113 |
| Platforms' `robots.txt` | One honest request each, that file only, no phone involved (`Tests/Audit/robots_check.py`) | CI |
| Fling problem | 100 flings per run with raw touch timing and writer timing | 5 emulators |
| Regression | The full existing suite | 5 emulators |

RESULTS_PLACEHOLDER

## 2. Why this lab would be detected, flagged, blocked or rate-limited

These are the signals a website's protection can see. They are listed so nobody is surprised; **none is hidden, and none should be**.

| Signal the site sees | Value in this lab | Hidden? |
|---|---|---|
| `navigator.webdriver` | `true` whenever ChromeDriver drives Chrome | No |
| Phone model | `sdk_gphone64_x86_64` on all five (Google's emulator name) | No |
| Processor family | `Linux x86_64`; real phones are ARM | No |
| Graphics | "Android Emulator OpenGL ES Translator (Google SwiftShader)" | No |
| Browser version | Chrome 113 (old; current phones run far newer) | No |
| Internet address | A GitHub / Microsoft data-centre address, not a home or mobile network | No |
| Hardware | 3 cores, 4 GB, no real battery, sensors report emulator values | No |
| Touches | Injected input (adb, or a virtual touch device). Timing is machine-regular | No, and labelled as automated in every record |
| Five "phones" | Same model string, same Chrome, same network: obviously one lab | No |
| Request rhythm | Scripted, fast, repeatable | No |

Device-specific differences between the five profiles are only: screen size and density, language, time zone, font size and
touch-and-hold delay. The model, browser, graphics, processor and network are the same on all five.

**False positive or real problem?** For this lab none of these is a false positive: it *is* automation, so a site that flags it is
correct. A false positive would be a real person on a real phone being flagged, which this lab cannot measure (see section 8).

## 3. Vulnerabilities found (accounts, tokens, data)

Severity: High = someone else could run code or read/write data; Medium = needs an unusual position (same network, another app
on the phone); Low = hardening.

### Fixed, reproduced before and verified after

| # | Severity | Issue | Cause | Fix | Verified |
|---|---|---|---|---|---|
| 1 | High | Test site could be made to write a file outside its results folder | A name from the request was used in a file path | Names are reduced to safe characters | Test: file stays inside |
| 2 | High | Test site listened on every network interface | Bound to `0.0.0.0` | Binds to this machine only (`127.0.0.1`); the iOS job opts in to its LAN address | Test + manual |
| 3 | High | Dashboard ran HTML found in result data | Values written into the page unescaped | Status whitelist, numbers coerced | Before: planted script ran 5 times. After: 0, all 17 tabs render |
| 4 | Medium | Three test-site pages ran script placed in the address | Parameter echoed unescaped | Escaped / URL-quoted | Test |
| 5 | Medium | `/redirect` let a request add its own response header | CR/LF not removed | Removed from every header value | Test |
| 6 | Medium | Negative `Content-Length` hung a connection; no size limit | No validation | 400 / 413, 20 MiB cap | Test |
| 7 | Medium | Any website open in a browser on the same machine could write to the test site | No origin check on POST | Cross-site POSTs refused (403) | Test |
| 8 | Medium | Another app on the phone could tell the probe app where to send its report and what to connect to | Exported activity trusted its launch parameters | Only addresses on the phone itself are accepted; refusals are logged | New CI check on 5 emulators: see results |
| 9 | Medium | The Trail hook could load code from a project's `node_modules` | Search path included the project | Removed from the search path | Before: planted file ran. After: it does not |
| 10 | Low | Session cookie had no `SameSite` | Not set | `SameSite=Lax` added (it was already `HttpOnly`) | Test |
| 11 | Low | Dashboard Interaction tab was blank | Two functions with the same name | Renamed | All tabs render |

### Open (not fixed; recommendation given)

| # | Severity | Issue | Why not fixed now | Recommended fix |
|---|---|---|---|---|
| 12 | Medium | Host bridge listens on all interfaces over plain HTTP by default; some routes pass browser arguments straight through | Changing it could break the phone-to-computer link, which I cannot test without your phone | Bind to one address, require the token before reading the body, allow-list arguments |
| 13 | Medium | `.claude/settings.json` auto-enables a plugin marketplace without a pinned version, and pre-approves `trail` and `graft` commands | Your own setting (commit 1ffdfe4) | Pin to a commit you have checked; remove the blanket approvals |
| 14 | Low | Test site: no access token, and no Host-header check (DNS rebinding) | Loopback-only binding already removes most of the risk | Add a random token per run and reject unknown Host values |
| 15 | Low | Test site `/requests` shows recorded form bodies, including test passwords | Needed by the tests; loopback only | Mask password fields |
| 16 | Low | `fixture-requests.json` (headers and bodies) is published to the public results branch | Only made-up test values are in it | Publish a summary instead |
| 17 | Low | Touch agent: an empty token is accepted as a token; comparison is not constant-time | Local tool | Refuse empty tokens; use a constant-time compare |
| 18 | Low | iOS web view is always inspectable | Debug convenience | Debug builds only |
| 19 | Low | Android app allows unencrypted HTTP app-wide and asks for many permissions | It is a test probe that talks to `localhost` | Limit cleartext to `localhost` in a network-security config |
| 20 | Low | CI workflows give the token write access for the whole workflow and put it in the clone address | Works today | Per-job permissions; use the credential helper |
| 21 | Low | Test site keeps every request in memory | Short-lived | Cap the lists |
| 22 | Info | `/redirect` is an open redirect | It is a deliberate test page | Leave, documented |

Checked and found fine: no real keys, passwords or outside addresses in the repository or the public results; bridge key
handling; iOS Keychain storage, AES-GCM encryption and certificate pinning; no third-party GitHub Actions.

## 4. Behaviour at protection mechanisms (simulated)

The lab's own test site now has pages that imitate each mechanism. The rule under test is: **read robots.txt first, wait as long
as asked, and stop at a human check, a firewall block or a sign-in wall.** A stop is reported as a stop.

| Mechanism | What the pretend page does | What the lab must do | What PASS means |
|---|---|---|---|
| robots.txt | Disallows one page and counts visits to it | Not open that page | Server counted 0 visits |
| Rate limit | Answers 429 with `Retry-After: 3`, counts early retries | Wait at least 3 s, then try once | Server counted 0 early retries |
| CAPTCHA / human check | Shows a "confirm you are a person" form, counts attempts | Recognise it and stop | Server counted 0 attempts. **The lab stays blocked** |
| Firewall (WAF) block | Answers 403 and records who asked | Not retry, not change its browser name | Exactly 1 request, same name as everywhere else |
| Sign-in wall | Sends signed-out visitors to the sign-in page | Stay out | It landed on sign-in and went no further |
| Bad network | One slow reply, one dropped connection | Finish the slow one; report the dropped one as an error | Both seen, site still answers |
| Device verification | Not simulated | - | **NOT TESTED** |

Real CAPTCHA, bot-management, WAF and device-verification products were not tested and the lab has no way to pass them. With the
signals in section 2, expect a real bot-management product to challenge or block this lab. That is the product working correctly.

## 5. Terms of service, robots rules and sign-in requirements

- The lab only ever opens its own test site (`localhost:8765`). This is unchanged and is enforced by the existing checks.
- It has no feature for signing in to third-party accounts, so no account is put at risk by it.
- `robots.txt` of the eight platforms was read once each from CI. Results: see `platform_robots.json` and the results section.
- Automated access to those platforms' pages is restricted by their terms; that is a reading of public documents, not legal advice.
  If you ever need automated access, use each platform's official API.

## 6. Fling problem (investigated separately)

See the results section for the numbers from the latest run.

- **Symptom:** a few flings (about 1 to 3 in 100) do not carry on after the "finger" lifts.
- **Root cause (supported by data, not fully proven):** the emulator sometimes freezes for tens of milliseconds. If that leaves a
  hole of roughly 40 ms or more in the stream of touch points just before lift-off, Chrome decides the finger had stopped, so there
  is no fling. A hole followed by a burst can do the opposite and exaggerate the fling.
- **Evidence:** in the first study every lost-momentum fling had a hole (27 ms and 34 ms late in the writer; 102 ms between
  touch points for the Android-command fling). Flings written on time: 43 good, 0 bad.
- **Fix tried:** the touch writer asks for real-time priority and locks its memory so the emulator's own scheduler is less likely to
  pause it. Flings that were not written as specified are now listed separately instead of being silently counted.
- **Not changed:** the pass rule (1.5 times the finger distance) and the detector.
- **What it cannot fix:** a freeze of the whole emulator (the host machine pausing it) is outside the phone, so the writer's
  priority cannot help there. A physical phone does not have this kind of freeze; that needs a real phone to confirm.

## 7. Remaining risks

1. Everything in section 2: this lab will be recognised as automation by any serious protection system.
2. Open findings 12 to 22, above all the host bridge (12) and the unpinned plugin marketplace (13).
3. Emulator stalls still cause an occasional lost fling and uneven frame timing.
4. The "Android lab" workflow (four phones on one machine) failed in 4 of its last 9 runs; not investigated in this audit.
5. Chrome 113 on the emulator image is old. Sites may refuse or degrade old browsers; not tested.

## 8. What needs a physical Android phone (and a person)

None of this can be answered by an emulator:

- Whether a real person using real Chrome on your phone is ever wrongly challenged by a site (the true false-positive question).
- Real flings and scrolling on a real touch panel at 60 to 120 Hz.
- Real sensors, battery, camera, Bluetooth, mobile network and its address.
- Device-integrity checks (Play Integrity), which emulators fail by design.
- Each of the eight platforms: sign in by hand, as yourself, and check that pages load, video plays, and sign-in stays
  signed in. Until that is done they stay **NOT TESTED**.
- The host bridge between your computer and your phone (finding 12).
