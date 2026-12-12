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
| Scrolling | 2 slow drags, 3 flings, 1 fling back, on a 300-row list | drags move the list 0.8 to 1.25 times the finger's distance. Flings carry on past 1.5 times the finger's distance, then slow down (70% of frames slower than the one before) and stop. |
| Sideways swipes | 6 swipes, random direction, length and speed. One is shorter than the page's 50 px threshold. | the page index after each swipe matches what the lab expected |
| Keyboard | type `tesr`, delete 1 letter, type `t case` (the on-screen keyboard is turned off so the keys go straight in) | the box holds `test case` |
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
- Multi-finger gestures (pinch, rotate) are not tested yet.
- The human reference data comes from a person on a physical iPhone (WebKit). The emulators run Android Chrome, so device and browser differences are part of every comparison.

## Results across four runs (all five phones each time)

| Run | Pass | Partial | Fail | Not tested | What changed after it |
|---|---|---|---|---|---|
| 49021262704 | 299 | 10 | 1 | 5 | Two measurement bugs fixed: the hold-menu time used Chrome's finger-down stamp, and the scroll stop used the last frame instead of the last movement. Typing: the keyboard is now turned off before the box appears. |
| 49023935124 | 308 | 2 | 0 | 5 | Stalls of 134 ms and 65 ms in the first model stroke on 2 phones. A per-stroke stall measure was added instead of hiding them. |
| 49026070921 | 306 | 4 | 0 | 5 | Typing check now waits up to 3 s for the last letter. Fling findings kept as they are. |
| 49028519770 | 309 | 1 | 0 | 5 | None. Xiaomi lost the last typed letter on the first attempt; it stays PARTIAL. |

The 5 NOT TESTED in every run are genuine human touch on a physical phone (row "Physical interaction").

Measured in the latest run:

- **Taps:**
  - coordinate error at most 0.36 CSS px on every phone
  - every target from 48 down to 10 px activated
  - every deliberate near miss ignored
- **Press and hold:** the menu opened 100–110 ms after each phone's own delay (400, 500, 600, 1000, 1500 ms), never for a shorter hold.
- **Path fidelity:**
  - model, input-command and replayed paths arrived within 0.3 CSS px of the drawn line on average, with duration ratio 1.000
  - before the timed writer, replays ran about 9 times too slow
- **Stalls:** strokes with a pause over 20 ms beyond the specification: 3 of 90 in runs 2 and 3, and 1 of 45 in run 4 (25 ms).
  - Every one was the first stroke of the pad task (model-0, run 1). Later strokes were even. The cause is not proven; the emulators have 3 cores each, so it is not simply too few cores.
- **Smoothness:** 95% of frames within 16.7 ms on all five. The longest single frame per phone was 0.77–1.28 s. When those long frames happen has not been analysed yet.
- **Latency:** touch to next frame was at most about 17 ms for 95% of touches.

Findings that stay open, because they come from Android's input command or the emulator, not from the test page:

- Android's `input swipe` flings were sometimes taken as plain drags by Chrome (3 of 4 on the Pixel in run 3).
- Android's `input text` sometimes lost its last letter (Device 5 in run 3, Xiaomi in run 4).
- The page reads the scroll position on the main thread, which can lag Chrome's compositor. So a fling's speed can look like it rises for a moment after release.

Every run, the behaviour detector still classified all 20 research sessions as what they really were, including the replays, which are now timing-faithful. The SHA-256 of the human dataset was the same before and after every analysis.

## Engineering decision

1. **Implemented completely:**
   - five independent emulated environments, each with its own seed, task order, settings, sessions and records
   - real Android input events: the input command, kernel touchscreen events, and key events
   - seeded, repeatable plans
   - tap and coordinate accuracy
   - gesture completion: holds, flings, swipes, typing, navigation, rotation
   - smoothness and latency
   - path fidelity and repeatability, and replay of recorded sessions with the recordings left unchanged
   - a separate label for every input source
   - the recorded-vs-generated measurement report
2. **Implemented with limitations:**
   - the emulators are not the makers' hardware; frame timing reflects software graphics
   - `adb input` sends straight, even-speed swipes only
   - multi-finger gestures are not tested yet
   - the human reference data comes from an iPhone, not Android
   - scroll speed is read from inside the page
3. **Needs physical Android hardware:**
   - genuine human touch on each maker's phone
   - real touch panels (sampling rate, pressure, contact size)
   - real GPUs and frame timing
   - the makers' own Android versions and browsers
4. **Not implemented, and why:** using the comparison to tune generated input toward human statistics, or any loop that lowers the difference to people. That would make automation harder to tell from a person, which is what fake accounts and fake engagement depend on. The plans use fixed formulas, and nothing reads `compare.py`'s output.
