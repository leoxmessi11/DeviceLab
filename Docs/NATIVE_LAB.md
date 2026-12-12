# Native lab: five Android systems, a native test app, and a dashboard

This part of DeviceLab tests **genuine Android** (Google's Android Emulator running Android 14) with a **native app**,
five devices at the same time. It sits next to the iPhone app, which stays as it was.

- Acceptance report with the latest evidence: [NATIVE_ACCEPTANCE.md](NATIVE_ACCEPTANCE.md)
- What websites and apps can observe: [INVENTORY.md](INVENTORY.md)

## The parts

| Part | Where | What it does |
|---|---|---|
| DeviceLab Probe (native Android app) | `Android/Probe` | Reads device, screen, memory, GPU, network, sensors; uses 14 permissions for real (camera picture, microphone recording, GPS, photos, test contact, notification, Bluetooth, nearby scan, files, motion, Health Connect test records, background job, biometric status, clipboard); records touches with their real input source; logs its own lifecycle; sends its report to the test website. Has buttons and a touch pad for a person too. |
| Native lab | `Tests/NativeLab/native_lab.py` | Starts five emulators at once, applies each profile, installs the app, answers Android's permission prompts by script, runs the app's tests, checks what the app read against what was set, sends touches, drives the app lifecycle, checks error handling, and opens Chrome on each phone. |
| Test website | `Tests/Fixture/server.py`, `inspect_page.py` | `/inspect` reads what any website can read and records gestures with honest labels; `/native/hello` and `/native/report` take the app's traffic; `/report?d=<device>` is the server's own record per device. |
| Dashboard | `Tests/Report/make_native_dashboard.py`, `native_dashboard.html` | Turns the lab's results into a web page: five devices side by side, inspector, comparison, permissions, touch paths, network, lifecycle, history, errors and the acceptance table. |
| Workflow | `.github/workflows/native.yml` | Builds the app and runs the lab on a GitHub Linux machine; results go to the `ci-results-native` branch. |

## The five devices

| Device | Screen applied | App language | Time zone | Test location |
|---|---|---|---|---|
| Samsung Galaxy S25 Ultra profile | 1440 × 3120, 600 dpi | ko-KR | Asia/Seoul | Seoul |
| Google Pixel 9 Pro profile | 1280 × 2856, 480 dpi | en-US | America/Los_Angeles | San Francisco |
| Xiaomi 15 Ultra profile | 1440 × 3200, 560 dpi | zh-CN | Asia/Shanghai | Shenzhen |
| vivo X200 Pro profile | 1260 × 2800, 480 dpi | hi-IN | Asia/Kolkata | Mumbai |
| Device 5 (configurable) | 1080 × 2400, 420 dpi | de-DE | Europe/Berlin | Berlin |

Each device is its own emulator with its own disk, so its app data, Chrome profile, cookies, permission states, touch
records and test history are its own. Every profile setting uses Android's own controls (`wm size`/`wm density`,
per-app language, the time-zone setting, the emulator's GPS, sensors and battery). **The emulators still report
themselves truthfully** (maker "Google", model "sdk_gphone64_x86_64", hardware "ranchu"); the lab and the dashboard
show that next to the profile and never hide it.

Change device 5: `--device5 '{"name": "My phone", "width": 1080, "height": 2340, "density": 440, "locale": "fr-FR", "tz": "Europe/Paris", "city": "Paris", "lat": 48.8566, "lon": 2.3522}'`.

## Run it on GitHub (no laptop needed)

1. Open the repository's **Actions** tab, pick **Native lab (five Android systems, native app)**, press **Run workflow**.
2. Wait about an hour. The results appear on the `ci-results-native` branch: `native-lab.log` (one line per check),
   `native-lab.json` (everything), screenshots and the camera pictures.
3. Build the dashboard from them:
   `python3 Tests/Report/make_native_dashboard.py <folder with the results> <output folder>`, then open
   `<output folder>/index.html` through any web server (for example `python3 -m http.server` in that folder).

## Run it on your own computer

You need a computer with hardware virtualization (most laptops) and about 16 GB of memory for five emulators.

1. Install Android Studio (it brings Google's Android SDK). Set `ANDROID_HOME` to its SDK folder.
2. In Android Studio's SDK Manager install: Android 14 platform (API 34), Build-Tools 34.0.0, Android Emulator,
   Platform-Tools and the system image "Google APIs Intel x86_64 Atom, API 34".
3. Build the app: `Android/Probe/build.sh` (makes `Android/Probe/build/devicelab-probe.apk`).
4. Start the test website: `python3 Tests/Fixture/server.py` (port 8765).
5. Optional, for Chrome: start ChromeDriver 113 (`chromedriver --port=9515`).
6. Run: `python3 Tests/NativeLab/native_lab.py --apk Android/Probe/build/devicelab-probe.apk --out out --chromedriver http://127.0.0.1:9515`.
   Use `--count 2` to start only two devices on a smaller computer.

## Use the app by hand on a real Android phone

1. On the phone: Settings → About phone → tap "Build number" seven times; then Developer options → USB debugging on.
2. Connect it with a USB cable and run `adb install Android/Probe/build/devicelab-probe.apk`.
3. Open **DeviceLab Probe**. Press **Permissions** (Android asks you for each), **Health**, then **Run tests**.
4. Draw on the touch pad with your finger: each stroke is recorded with Android's own input device. On a physical
   phone, a finger comes through the touchscreen driver. The app still says "origin not proven", because it cannot prove
   a person did it. A test by a person is recorded as such in the acceptance report only when a person really did it.
5. To send the report to the test website from the phone, run `adb reverse tcp:8765 tcp:8765` first.

Only this connected-phone test can show the maker's real hardware. The lab never makes an emulator claim to be one.

## Limits that stay

- **No physical phones were connected**, so maker hardware, real sensors, real camera and microphone, real
  fingerprint and genuine human touch are NOT TESTED.
- The emulators' microphones have no sound coming in, so a recording is silence. The app reports this as PARTIAL.
- Biometric checks need an enrolled finger and a person; the app reports only what Android says is available.
- Health Connect permissions are granted on Health Connect's own screen if the lab's script can complete it. If it
  can't, the lab uses `pm grant`, and the report says which was used.
- The test website uses plain HTTP on the test machine, so there is no TLS to inspect. Every report says so.
