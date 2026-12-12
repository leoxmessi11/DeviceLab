Made from run 49028519770 by `Tests/TouchQA/compare.py`. How the touch tests work: [TOUCH_QA.md](TOUCH_QA.md).

# Recorded people and generated touch input: measurements

The same measurements taken on recorded people (physical iPhone) and on each kind of generated input (emulated Android phones). It shows how they differ; it does not rate anything as human, and nothing here feeds back into the generator.

Human dataset: 5 sessions, SHA-256 612ee531e141ee9e, unchanged by this analysis: True.

| Measure (median, n, difference vs people) | Recorded people (physical iPhone) | Replay of recorded people (emulator, driver) | Model paths (emulator, driver) | Android input command (emulator) | Page-simulated events (emulator) |
|---|---|---|---|---|---|
| Swipe duration (ms) | 92 (n 27) | 108 (n 41, D 0.36) | 478.6 (n 20, D 1.0) | 299.2 (n 30, D 1.0) | 319.9 (n 20, D 1.0) |
| Time between touch samples in a swipe (ms) | 16 (n 27) | 16.7 (n 41, D 0.58) | 12.2 (n 20, D 0.7) | 16.6 (n 30, D 0.44) | 32.0 (n 20, D 1.0) |
| Straightness (straight distance / path length) | 0.992 (n 27) | 0.995 (n 41, D 0.35) | 0.886 (n 20, D 0.9) | 1.0 (n 30, D 0.96) | 1.0 (n 20, D 1.0) |
| Largest sideways deviation (share of swipe length) | 0.032 (n 27) | 0.029 (n 41, D 0.19) | 0.234 (n 20, D 0.9) | 0.0 (n 30, D 1.0) | 0.0 (n 20, D 1.0) |
| Where the top speed falls (share of the swipe's time) | 0.267 (n 27) | 0.672 (n 41, D 0.46) | 0.459 (n 20, D 0.56) | 0.999 (n 30, D 0.73) | 0.25 (n 20, D 0.35) |
| Tap duration (ms) | 41 (n 41) | 40.6 (n 41, D 0.2) | — | 0.5 (n 40, D 1.0) | 88.0 (n 40, D 0.98) |
| Tap distance from the target centre (CSS px) | 14.8 (n 41) | 14.7 (n 41, D 0.12) | — | 0.224 (n 40, D 1.0) | 0.0 (n 40, D 1.0) |

Registration (paths the page recorded / paths the lab sent, touch QA pad): Replay of recorded people (emulator, driver) 15/15; Model paths (emulator, driver) 20/20; Android input command (emulator) 10/10

Difference is the Kolmogorov-Smirnov D against the recorded people: 0 means the two sets of numbers are spread the same way, 1 means they do not overlap. A small difference is not evidence of a person or of authenticity, and with few gestures it is uncertain. iPhone (WebKit) and emulated Android (Chrome) sample touches differently, so part of every difference comes from the device and browser, not from who or what moved.

Not done: no parameter of the generator is set from these numbers; no search for settings that lower the difference; no claim that a small difference means human or authentic.
