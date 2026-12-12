# Interaction research: telling people, scripts, simulations and replays apart

## What it is

A short task page, the **touch research page** (`Tests/Research/research.html`). It has four tasks: tap 8 dots,
swipe 4 cards, scroll a list to the end, and type one sentence. While you do them, it records every touch point (position,
time, contact size, pressure, and the browser's own `isTrusted` flag), every scroll and the timing of each letter.
It records nothing else that is typed.

The same page is used four ways:

| Kind | Who or what moves | Where | How it is labelled |
|---|---|---|---|
| **Human** | a person, with their finger | the person's own phone, through the private artifact link | the person ticks "I am a person, doing these tasks myself" |
| **Standard automated testing** | the lab's script, `adb input tap / swipe / text` (what UI Automator and Appium do) | Chrome on each of the five Android emulators | `mode=scripted` in the page address |
| **Simulated** | the page's own script makes the events | Chrome on each emulator | `mode=simulated` |
| **Replay** | a person's recorded session, sent again through the emulator's touchscreen driver with its timing | Chrome on each emulator | `mode=replay` |

Every session keeps its label. Automated sessions are never labelled human.

## How the analyser decides

`Tests/Research/analyse.py` measures each session and classifies it **without looking at its label**. It then checks the
result against the label. In order:

1. **Simulated**: the browser marks most gestures `isTrusted = false`.
2. **Automated (declared)**: the browser reports `navigator.webdriver = true`.
3. **Replay**: the swipes have the same shape and length as a recorded session's, or at least 6 of 8 taps land on the same
   spot as in a recorded session (within 0.4% of the screen).
4. **Automated (machine regularity)**: at least two of these: taps that never move, tap lengths that hardly vary,
   ruler-straight swipes, taps on the exact centre of the dot, identical pauses between taps, one contact size for
   every touch.
5. **Person-like**: none of the above. This is not proof of a person.

## Lessons from the data so far

- **People are consistent.** The first version of the replay check compared only the rhythm of the pauses between taps. It
  flagged 3 of the 5 real iPhone sessions as replays, because a person repeating the task keeps almost the same rhythm.
  The check now also requires the taps to land on the same spots. A person never does that twice; a replay does.
- **Some signs depend on the device.** On the iPhone, a finger tap shows no movement in the page's events either, so
  "taps never move" is only a weak sign there.
- **The clearest machine signs** are the browser's own flags, perfectly straight swipes, taps on the exact centre, and
  identical pauses.

## How to add sessions

1. Open the research artifact on your phone, tick the box, and do the four tasks. Repeat as often as you like.
2. Claude reads the saved rows and runs `Tests/Research/export_artifact.py`. It writes them to
   `Docs/qa/research/human-sessions.json` without the time zone and language, because the repository is public.
3. The next lab run replays them on the emulators (labelled replay), and the analyser report is regenerated.

## Limits

- The human sessions come from one person on an iPhone (WebKit). The automated sessions come from Chrome on Android
  emulators. More people and real Android phones would make the comparison fairer.
- This is a **detector**. The lab does not tune its automation to avoid detection, and it does not present automated
  activity as human.
