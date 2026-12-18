# Touch QA: touchscreen tests on the five emulated phones

Touch QA checks that touch input works on each phone: taps land where aimed, near misses do nothing,
press-and-hold follows the phone's own setting, scrolling follows the finger, and so on.
It also measures how faithfully the lab reproduces a specified movement, and it compares recorded people with generated input.
That comparison is a measurement only.

Code: `Tests/TouchQA/` (page `touchqa.html`, lab side `touchqa_lab.py`, timed touch writer `touchplay.c`, comparison `compare.py`).
It runs as the "touch QA" step of the native lab (`Tests/NativeLab/native_lab.py`), on every phone at the same time.
Latest results: the **Touch QA** row of [NATIVE_ACCEPTANCE.md](NATIVE_ACCEPTANCE.md), the Touch QA view of the dashboard,
and [TOUCH_COMPARE.md](TOUCH_COMPARE.md).

## Input sources (every touch is labelled with one)

| Label | What it is | What Android and Chrome see |
|---|---|---|
| `os-input/adb` | Android's `input` command (InputManager injection, like UI Automator) | a touch; Android itself flags it as injected |
| `os-input/driver` | events written into the emulator's virtual touchscreen. The path comes from a fixed formula in `touchqa_lab.py` (model-generated). | a touch from the touchscreen device |
| `os-input/driver (two fingers)` | the same, with two fingers at once (multi-touch slots 0 and 1). Android's input command has no two-finger mode. | two touches from the touchscreen device |
| `replay/driver` | a swipe from the human research dataset, moved into the pad and written the same way | a touch from the touchscreen device |
| `os-input/adb (key event)` | Android key events (letters, delete, back) | key presses |
| `os setting` | screen rotation through Android settings | an orientation change |

Physical touch on a physical Android phone is **not** part of this step. It stays NOT TESTED in the "Physical interaction" row until a person tests a real phone.
Browser automation (ChromeDriver) is used by the separate compatibility step, not here.
"Trusted" in the results means Chrome received the event as real touch input from Android. It never means a person.

## What is tested, and the pass rules

These rules were written before the first run and are fixed in `judge()` in `touchqa_lab.py`.

| Check | How | PASS when |
|---|---|---|
| Tap accuracy | 8 targets, 48 down to 10 CSS px, random places. 3 deliberate near misses (half the target size + 10 px off centre) come first. | every aimed tap activates its target, and no near miss activates anything |
| Touch-coordinate accuracy | where the page saw each tap vs where the lab aimed | largest error at most 2 CSS px |
| Press and hold | 4 holds: 120 ms, just under the phone's touch & hold delay, and 2 well over it. Sent through both the input command and the driver. | the hold menu (`contextmenu`) opens only for the long holds, within 300 ms of the phone's own delay |
| Scrolling | 2 slow drags, 3 flings, 2 flings sent by the driver, 1 fling back, on a 300-row list. Results are also given per input source. Each gesture is paired with the page's touch by time; a touch the page never saw is reported as missing. | drags move the list 0.8 to 1.25 times the finger's distance. Flings carry on past 1.5 times the finger's distance, then slow down (70% of frames slower than the one before) and stop. |
| Sideways swipes | 6 swipes, random direction, length and speed. One is shorter than the page's 50 px threshold. | the page index after each swipe matches what the lab expected |
| Keyboard | type `tesr`, delete 1 letter, type `t case` (the on-screen keyboard is turned off so the keys go straight in). The page also lists every key that reached the box. | the box holds `test case` on the first attempt (a second attempt that works is PARTIAL) |
| Two-finger gestures | pinch out (about 1.6 to 2.2 times), pinch in (about 0.5 to 0.65 times) and a turn of 30 to 60 degrees either way, in random order, each 400 to 800 ms. The page reads scale and turn from the two fingers' last points. | scale within 5% and turn within 5 degrees of what the lab drew, for all three |
| Navigation | open level 1, then level 2, then Android's back key twice | the levels seen are 0, 1, 2, 1, 0 |
| Orientation | 3 taps on a counter, turn to landscape, turn back, 1 tap | the page reflowed both ways and the counter kept its value (3, then 4) |
| Path fidelity | model paths and an input-command line, each sent twice, plus up to 3 recorded human swipes replayed | every path registered, with mean distance from the drawn line at most 2 CSS px. Timing is reported, not graded. |
| Repeatability | the same specified path sent twice | the two recordings differ by at most 2 CSS px on average |
| Smoothness | every frame interval while the lab was touching | 95% of frames within 34 ms (30 fps) |
| Input-to-frame latency | a touch event to the next drawn frame | 95% within 100 ms |
| Device independence | checked after all phones finish | each phone's plan differs from the other four, and its settings read back as set |

## Each phone on its own

- **Seed:** each phone's seed comes from the run id and the phone's id. The seed alone sets:
  - the task order (rotation always comes last, because the page reflows)
  - the target sizes and places
  - which input source each tap and hold uses
  - the swipe lengths, directions and speeds
  - the model paths
- **Repeating a run:** `--touchqa-seed <base>` repeats every plan exactly. The seed and a hash of the plan are saved with the results.
- **Settings per phone:** each phone gets its own font size and touch & hold delay (Accessibility) before the test. Both are read back to confirm, and set back to normal afterwards.

  | Phone | Font size | Touch & hold delay |
  |---|---|---|
  | Samsung | 1.1 | 500 ms |
  | Pixel | 1.0 | 400 ms |
  | Xiaomi | 1.3 | 1000 ms |
  | vivo | 0.9 | 600 ms |
  | Device 5 | 1.15 | 1500 ms |

- **Already separate from earlier steps:** language, time zone, location, screen size and density, the app's data, and Chrome.

## The timed touch writer

Android's `sendevent` starts one program per event. That is three per touch sample, about 100 ms per sample on these emulators. So a replayed 90 ms swipe took about 800 ms.

`touchplay.c` writes the same Linux multi-touch events from one process, each sample at its specified time on an absolute clock. It is built on the runner with the machine's own `gcc -static` and pushed to the emulator. If it cannot be built or run, the lab falls back to `sendevent` and records which writer it used (`driver_writer` in the results).

The target of this fix is the specified path: the specification the lab wrote, or the recording being replayed. The goal was not resemblance to people.

## Recorded people and generated input (`compare.py`)

- **What it measures:** for every source, the same features on every gesture: swipe duration, time between samples, straightness, largest sideways deviation, where the top speed falls, tap duration, and distance from the target centre.
- **What it reports:** the median, quartiles and count per source, plus a Kolmogorov-Smirnov D against the recorded people, and how many paths registered.
- **Separate datasets:**
  - recordings of people: `Docs/qa/research/human-sessions.json`. It is read only, and its SHA-256 is checked before and after each analysis.
  - generated input: the lab's results.

The boundary is kept in the code, not only in this text:

- The lab never reads `compare.py`'s output. The touch QA plans depend only on the seed and the fixed formulas and ranges in `touchqa_lab.py`.
- No parameter search, no fitting to the human dataset, and no loop that lowers the difference.
- A small difference is not reported as human, authentic or "passing". There is no PASS/FAIL on similarity at all.
- The behaviour detector (`Tests/Research/analyse.py`) is unchanged. If it ever stopped catching generated sessions, that would be recorded as a detector weakness to fix, not as a goal reached.

## Limits

- All five phones are Google's Android Emulator (Android 14, x86_64, software graphics). These are not the makers' phones, and frame timing reflects the emulator, not phone hardware.
- `adb input swipe` sends only a straight line at a steady pace, so its path fidelity covers start, end and line only.
- Two-finger gestures are sent only by the driver. Three or more fingers are not tested.
- The human reference data comes from a person on a physical iPhone (WebKit). The emulators run Android Chrome, so device and browser differences are part of every comparison.

## Results across seven runs (all five phones each time)

| Run | Pass | Partial | Fail | Not tested | What changed after it |
|---|---|---|---|---|---|
| 49021262704 | 299 | 10 | 1 | 5 | Two measurement bugs fixed: the hold-menu time used Chrome's finger-down stamp, and the scroll stop used the last frame instead of the last movement. Typing: the keyboard is now turned off before the box appears. |
| 49023935124 | 308 | 2 | 0 | 5 | Stalls of 134 ms and 65 ms in the first model stroke on 2 phones. A per-stroke stall measure was added instead of hiding them. |
| 49026070921 | 306 | 4 | 0 | 5 | Typing check now waits up to 3 s for the last letter. Fling findings kept as they are. |
| 49028519770 | 309 | 1 | 0 | 5 | None at the time. Xiaomi typing read `test cas`; see the correction below. |
| 49153552552 | 312 | 3 | 0 | 5 | New: two-finger gestures, driver flings, key log, frame times per stroke. Two lab bugs found and fixed (below). |
| 49155993860 | 313 | 2 | 0 | 5 | Typing and scrolling now PASS on all five. The page's pinch result now comes from the fingers' last points. |
| 49158450501 | 314 | 1 | 0 | 5 | None. Two-finger gestures PASS on all five. One Samsung driver fling measured unevenly (PARTIAL, rule unchanged). |

The 5 NOT TESTED in every run are genuine human touch on a physical phone (row "Physical interaction").

Measured in the last two runs (49155993860, and 49158450501, the latest):

- **Taps:** every target from 48 down to 10 px activated, every deliberate near miss ignored.
- **Press and hold:** the menu opened only for long holds, shortly after each phone's own delay.
- **Scrolling:** in run 6, all 8 gestures right on all five phones, including 2 of 2 driver flings and 4 of 4 input-command flings per phone.
  - In run 7, the same except one Samsung driver fling. It moved 958 px and stopped, but its measured speed per 100 ms went up and down (172, 112, 181, 51, 124 ...).
  - So only 67% of its steps were slower than the one before; the rule needs 70%. It stays PARTIAL; see "Scroll speed read late" below.
- **Typing:** `test case` on the first attempt on all five, in both runs.
- **Two fingers:** pinch out and pinch in within 1% on all five. The turn matched within 1 degree on four phones.
  - Device 5's page said -45.3 degrees for a -52 degree turn, so that check is PARTIAL in this run.
  - Its own touch record shows exactly -52.0 degrees. The page had taken the value from the last drawn frame, and a 100 ms frame took in the last moves and the lift together.
  - The page now uses the fingers' last points and still reports the last-frame value next to it.
  - In run 7 all three gestures passed on all five phones: turn within 0.1 degrees, scale within 0.1%. The last-frame values differed by up to 0.04 in scale, which shows why they are not used.
- **Path fidelity:** within 0.3 CSS px of the drawn line on average, duration ratio about 1.000.
- **Stalls:** in run 6, 1 of 45 strokes (vivo, the first pad stroke, 127 ms). The page's longest frame during that stroke was 900 ms. None in run 7.
  - So this stall was the page itself freezing (its main thread), not the touch writer.
  - Runs 5 and 7 had no stall at all. One case is not proof that every earlier stall was the same.
- **Smoothness and latency:** 95% of frames within 34 ms and 95% of touches drawn within 100 ms, on all five.

Two lab bugs found in run 49153552552 and fixed. Both were in the lab's measurement, not in Android or Chrome:

- **Typing read too early (corrects the earlier finding).** The page sends one network message per typed letter, and these can arrive out of order. The lab used the last message to arrive.
  - Xiaomi's page record shows the box held `test case`, with all 11 keys, while the lab read `test cas`.
  - Messages now carry the page's own count, and the lab uses the highest.
  - So the earlier finding "Android's `input text` sometimes loses its last letter" (Device 5 in run 3, Xiaomi in runs 4 and 5) was this bug. It is withdrawn.
- **Scroll gestures paired by position.** On vivo the page never saw the first driver fling. Every later gesture was then judged against the wrong plan entry: a drag was judged as a fling and a fling as a drag.
  - Pairing is now by time. The missing touch is reported as "the page saw no touch for this gesture".

Findings that stay open, because they come from Android, Chrome or the emulator, not from the test page:

- **A touch that never arrived:** vivo, run 49153552552, the first fling of the scroll task, sent by the driver. The writer reported success, but the page saw no touch and no scroll. The other four phones saw their first fling within 0.2 to 0.33 s. The cause is not known. Seen once in 6 runs.
- **Flings from Android's `input swipe`:** sometimes taken as plain drags by Chrome (3 of 4 on the Pixel in run 3). Not seen in the last two runs.
- **Scroll speed read late:** the page reads the scroll position on the main thread, which can lag Chrome's compositor. So a fling's speed can look like it rises for a moment after release (Xiaomi, one driver fling, run 49153552552).
- **Page freezes:** single frames of 0.1 to 1.3 s on the emulators (software graphics). They explain the vivo stall above and the Device 5 pinch reading.

Every run, the behaviour detector still classified all 20 research sessions as what they really were, including the replays, which are now timing-faithful. The SHA-256 of the human dataset was the same before and after every analysis.

## Engineering decision

1. **Implemented completely:**
   - five independent emulated environments, each with its own seed, task order, settings, sessions and records
   - real Android input events: the input command, kernel touchscreen events, and key events
   - seeded, repeatable plans
   - tap and coordinate accuracy
   - gesture completion: holds, flings, swipes, typing, navigation, rotation
   - two-finger pinch and turn, through the timed touch writer
   - smoothness and latency
   - path fidelity and repeatability, and replay of recorded sessions with the recordings left unchanged
   - a separate label for every input source
   - the recorded-vs-generated measurement report
2. **Implemented with limitations:**
   - the emulators are not the makers' hardware; frame timing reflects software graphics
   - `adb input` sends straight, even-speed swipes only
   - two-finger gestures only through the driver; three or more fingers not tested
   - the human reference data comes from an iPhone, not Android
   - scroll speed is read from inside the page
3. **Needs physical Android hardware:**
   - genuine human touch on each maker's phone
   - real touch panels (sampling rate, pressure, contact size)
   - real GPUs and frame timing
   - the makers' own Android versions and browsers
4. **Not implemented, and why:** using the comparison to tune generated input toward human statistics, or any loop that lowers the difference to people. That would make automation harder to tell from a person, which is what fake accounts and fake engagement depend on. The plans use fixed formulas, and nothing reads `compare.py`'s output.

## Re-run four days later (runs 50144650395 and 50148898345)

No Touch QA code changed between these and run 7.

- **Touch QA:** taps, holds, sideways swipes, typing, navigation, rotation, two-finger gestures, path fidelity, repeatability, smoothness and latency passed on all five phones in both runs. No stalls.
- **Scrolling is the one check that still varies from run to run:** PARTIAL on 3 phones in the first run and on 1 phone in the second. The cases:
  - two flings whose measured speed went up and down (67% of steps slowing; the rule needs 70%)
  - one driver fling (vivo) and one input-command fling (Xiaomi) that Chrome took as a plain drag, with no momentum
- **Found outside Touch QA:** the compatibility step's "touch responsiveness" check had never measured properly.
  - It timed from the touch event's own timestamp, which is not on the page's clock for ChromeDriver's touches.
  - Earlier runs read about -100,000,000 s and passed its "under 500 ms" rule only because the number was negative. Those PASS results were false.
  - It now times from when the page receives the touch (32 to 33 ms on all five) and accepts only 0 to under 500 ms.
  - Touch QA's own latency check always used the page's clock and was not affected.

## Audit runs (50186561704, 50190029517, 50193698271)

Full write-up: `Docs/SECURITY_AUDIT.md`. For Touch QA:

- **Fling study added** (20 flings per phone per run, raw touch timing and writer timing recorded).
- **Touch writer now runs with real-time priority.** Writer stalls over 15 ms: 7 of 50 flings before, 0 of 150 after. Writer
  flings that lost momentum: 2 of 50 before, 0 of 150 after (likely fixed; small numbers). Android `input swipe` flings: still about
  1 lost in 100 (not fixed).
- **Lab bug fixed:** taps were matched by list position. On one run the page did not see the first tap (Vivo) and two checks read
  FAIL with a "527 px error", although the other ten taps were within 0.3 px. Taps are now matched by where they landed; an unseen
  tap is reported and gives PARTIAL.
- **Smoothness:** the fling study's frames are reported separately from the Smoothness check (same tasks as before).
- Final run: 354 PASS, 1 PARTIAL (a Device 5 fling that slowed unevenly), 5 NOT TESTED, of 360 checks.

## What needs a person

These cannot be done by the lab, and they stay NOT TESTED until a person does them.

1. **A real Android phone.** Follow "Use the app by hand on a real Android phone" in [NATIVE_LAB.md](NATIVE_LAB.md).
   - The "Physical interaction" row changes only after a person has really touched that phone, and only for that maker.
   - The automated Touch QA step runs on the emulators only. It has no mode for a USB phone yet.
2. **More recordings of people.** Open the touch research page on the phone, signed in to claude.ai, and do its tasks with your finger.
   - Each session is saved with the user agent and platform the page itself recorded, so an iPhone session stays an iPhone (WebKit) session.
   - `compare.py` reads them on the next run. It only measures; nothing in the lab is changed by them.
