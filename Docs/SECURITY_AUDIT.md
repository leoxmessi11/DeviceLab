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

### Results

Three full runs on the five emulators were needed. Nothing is hidden: the first two were red.

| Run | PASS | FAIL | PARTIAL | NOT TESTED | What went wrong |
|---|---|---|---|---|---|
| 50186561704 | 349 | 5 | 1 | 5 | The new Security check itself had a bug (it misread "no such file" as a result). The app had refused correctly. |
| 50190029517 | 352 | 2 | 1 | 5 | Vivo: one tap was not seen by the page and the lab compared every later tap with the wrong one (lab bug). Pixel: one lost fling. |
| 50193698271 | **354** | **0** | **1** | 5 | One Device 5 fling carried on but slowed down unevenly. |

- **Before the audit: 314 of 315 automatic checks passed. After: 354 of 355.** The suite grew by 8 checks per phone (40 in
  all). No existing check was removed or loosened. The 5 NOT TESTED are "a real person's finger on a real phone", as before.
- New checks, final run, all five phones: Security 1 of 1, Protection 6 of 6, Fling study 1 of 1.
- Test-site security tests: 13 of 13 pass in CI. Run against the old code, the 7 vulnerability tests all fail, as they should.
- iPhone-simulator suite (it uses the same test site): 516 PASS, 0 FAIL. Its first attempt had one FAIL ("Open a new tab" still
  loading after 6 s); the page involved was not changed and the re-run of the same commit passed, so this is recorded as a flaky
  test, cause not established.
- Four-phones-on-one-machine workflow: passed on the last run; failed twice before it during the audit, once from a racy
  bridge test (fixed, see 23) and once from its known overload problem (see section 7).
- Detector agreement 20 of 20 and the recorded-people data set (5 sessions) are unchanged.

**Platforms: all NOT TESTED.** What their `robots.txt` says to an automated visitor that is not named in the file
(`Docs/qa/audit/platform_robots.json`):

| Platform | robots.txt for "any other robot" | Tested with the lab? |
|---|---|---|
| Instagram | Disallow everything | NOT TESTED |
| Facebook | Disallow everything | NOT TESTED |
| Reddit | Disallow everything | NOT TESTED |
| X | Disallow everything | NOT TESTED |
| YouTube | 21 disallowed areas (sign-in, comments, live chat, search results and more) | NOT TESTED |
| Google | 171 disallowed areas, including search | NOT TESTED |
| TikTok | 16 disallowed areas (sign-in, search, embeds and more). Answered 503 on the last run, 200 on an earlier one | NOT TESTED |
| Beehiiv | 39 disallowed areas | NOT TESTED |

Four of the eight tell unnamed robots to stay out completely. That alone settles the question of pointing the automated phones
at them: the answer is no.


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
| 8 | Medium | Another app on the phone could tell the probe app where to send its report and what to connect to | Exported activity trusted its launch parameters | Only addresses on the phone itself are accepted; refusals are logged | New check passes on all 5 emulators (2 runs): both requests refused and logged, saved address unchanged, no connection started. The "before" was confirmed by reading the code and by the lab itself using those parameters, not by a live attack |
| 9 | Medium | The Trail hook could load code from a project's `node_modules` | Search path included the project | Removed from the search path | Before: planted file ran. After: it does not |
| 10 | Low | Session cookie had no `SameSite` | Not set | `SameSite=Lax` added (it was already `HttpOnly`) | Test |
| 11 | Low | Dashboard Interaction tab was blank | Two functions with the same name | Renamed | All tabs render |

### Test and lab defects found during the audit (not security holes)

| # | Severity | Issue | Cause | Fix | Verified |
|---|---|---|---|---|---|
| 23 | Low | A bridge test failed now and then | The test read the traffic log in the same instant the reply arrived | The test waits up to 3 s for the last entry; the expected list is unchanged | Failed once in CI, passed in the next two runs and locally |
| 24 | Medium (false results) | One unseen tap made two checks read FAIL with a 527 px "error" | Taps were matched by list position | Matched in order by where they landed; an unseen tap is reported and gives PARTIAL | Replayed on the failing run's saved data and on two other runs; then a clean live run |
| 25 | Low | The new Security check read FAIL while the app behaved correctly | It treated `cat`'s error text as file content | It looks for an actual result and records what it read | PASS on all five in the next two runs |
| 26 | Low | Fling study frames were mixed into the Smoothness check | New task added to an old aggregate | Study frames reported separately | Smoothness PASS on all five in three runs |
| 27 | Open | On one run the page did not see the first tap of the tap task (Vivo) | Not known | None yet; it is now reported instead of being mis-scored | - |
| 28 | Open | iPhone-simulator "Open a new tab" timed out once | Not known; passed on re-run | Look at the 6 s limit on a slow simulator | - |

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

**Symptom.** A few flings (1 to 3 in 100) did not carry on after the "finger" lifted, or carried on unevenly.

**What was measured.** A new study sends 20 flings per phone per run (10 by each input method) and records every raw touch the
page receives, plus, for the lab's own touch writer, how late each touch point was written.

| | Before (1 run, 100 flings) | After (3 runs, 300 flings) |
|---|---|---|
| Lab's touch writer: flings written more than 15 ms late | 7 of 50 | **0 of 150** |
| Lab's touch writer: largest stall | 35 ms | 13.6 ms |
| Lab's touch writer: flings that lost momentum | 2 of 50 | **0 of 150** |
| Android's own `input swipe` command: flings that lost momentum | 1 of 50 | 1 of 150 |

**Root cause, as far as the data goes.** The emulator sometimes pauses a program for tens of milliseconds. When the lab's touch
writer was paused in the middle of a fling, the touch points arrived with a hole and Chrome saw a finger that had stopped. Both
lost-momentum flings from the writer had such a stall (27 ms and 34 ms); no on-time fling was ever lost (193 of 193).

**Fix.** The writer now asks Android for real-time priority and keeps its memory locked, so it is not paused. It was confirmed
active on every fling (`real_time_priority: true`). It makes the writer more exact; it does not slow anything down, and no pass
rule was changed. Flings that are not written as specified are now counted and shown instead of being silently included.

**What is honest to claim.**
- The writer's stalls are fixed: 7 of 50 before, 0 of 150 after. That is a clear difference.
- "Lost flings from the writer are fixed" is *likely but not proven*: 2 of 50 before against 0 of 150 after is encouraging, but the
  numbers are small.
- **Not fixed:** flings sent with Android's own `input swipe` command still fail about 1 time in 100. That command is part of
  Android; the lab cannot see inside it, so the cause there is assumed to be the same kind of pause but is not measured.
  Recommendation: use the lab's writer when a fling must be exact, and treat `input swipe` flings as best effort.
- **Not fixed:** uneven slowing-down. In the last run one Device 5 fling carried on (3.7 times the finger distance) but slowed in
  jerky steps (PARTIAL). That is the emulator drawing frames unevenly with software graphics; priority for the writer cannot change it.
- The touches the *page* sees are grouped per drawn frame (about 3 per fling here, often 75 ms apart), so the page cannot show
  where the hole was. Only the writer's own clock can. An earlier idea of mine, "any 40 ms gap seen by the page kills a fling", was
  wrong: almost every good fling has such a gap on the page side.
- A physical phone has no emulator pauses. Whether flings are perfect there needs a real phone.

## 7. Remaining risks

1. Everything in section 2: this lab will be recognised as automation by any serious protection system.
2. Open findings 12 to 22, above all the host bridge (12) and the unpinned plugin marketplace (13).
3. Emulator stalls still cause an occasional lost `input swipe` fling, uneven slowing-down, and now and then a touch or a few touch points the page never sees (findings 27 and the Device 5 path with 24 of 31 points in the first run).
4. The "Android lab" workflow runs four emulators on one 4-core machine. When one emulator's Chrome is slow to start, the "all busy at the same moment" check fails (seen once in this audit, and in about 4 of its last 10 runs). Cause: too little machine for four emulators. Recommended: three emulators, or one machine each as the five-phone lab does. Not changed here.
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
