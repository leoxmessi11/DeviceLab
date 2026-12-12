# What a mobile app can see on an Android phone

This is a map of what any Android app, a video app like YouTube or a social app like Instagram included, is
technically able to read. For each item it says whether the app can just read it, must ask the person first, or is
blocked by Android. The last column says what DeviceLab's own test app actually read on the five emulated phones
(run 48999421643, Android 14).

It describes what Android **allows**. What a particular app really collects is set out in that company's own privacy
policy. Google's and Meta's policies both say they collect device details, connection details, identifiers and how
the app is used. This page does not claim any detail of their code.

Legend: **Free** = readable with no question to the person. **Ask** = Android shows a permission prompt, and the
person can refuse. **Special** = the person must switch it on in Settings. **Blocked** = ordinary apps cannot get
it on Android 14.

## Device and system

| What | How an app reads it | Access | What DeviceLab read on the emulators |
|---|---|---|---|
| Maker, model, product, hardware | `android.os.Build` | Free | `Google`, `sdk_gphone64_x86_64`, hardware `ranchu`, board `goldfish_x86_64`. This is the emulator's real identity, and it is reported as an emulator. |
| Android version, security patch, build | `Build.VERSION`, `Build.FINGERPRINT` | Free | Android 14 (SDK 34), patch 2023-09-05, `…:userdebug/dev-keys` (a test build, as Google's emulator images are) |
| Processor type and cores, memory, storage, battery | `Build.SUPPORTED_ABIS`, `Runtime`, `ActivityManager.MemoryInfo`, `StatFs`, battery broadcast | Free | x86_64, 3 cores; memory and storage as set; battery level as set by the lab |
| Graphics chip | OpenGL `GL_RENDERER` | Free | `Android Emulator OpenGL ES Translator (Google SwiftShader)`: software graphics, which shows it is an emulator |
| Screen size, density, refresh rate | `WindowMetrics`, `DisplayMetrics`, `Display` | Free | each profile's own size and density, for example 1440×3120 at 600 dpi |
| Hardware features (camera, NFC, fingerprint…) | `PackageManager.hasSystemFeature` | Free | full list in the dashboard |
| Language, region, time zone | `Locale`, `TimeZone` | Free | each profile's own, for example `ko-KR`, `Asia/Seoul` |
| App's own version | `PackageManager.getPackageInfo` (own package) | Free | DeviceLab Probe build |
| Other installed apps | `PackageManager` | **Blocked** in general since Android 11. An app sees only the apps it declares, unless it holds `QUERY_ALL_PACKAGES`, which Google Play allows only for a few kinds of app. | not attempted |
| IMEI, hardware serial | `TelephonyManager.getImei`, `Build.getSerial` | **Blocked** since Android 10 (system apps only) | not read by the test app |
| Android ID | `Settings.Secure.ANDROID_ID` | Free, but different for each app-signing key and user since Android 8 | not read by the test app |
| Advertising ID | Google Play services | Free if the app declares `AD_ID` (Android 13+); the person can delete it | not used |
| Whether the phone is genuine | Play Integrity API (asks Google) | Free to ask | not used. Google's emulators do not pass the "genuine device" check, which is correct. |

## Network

| What | How | Access | What DeviceLab read |
|---|---|---|---|
| Online or not, Wi-Fi or mobile, metered, speed estimate | `ConnectivityManager` | Free (`ACCESS_NETWORK_STATE` is granted at install) | Wi-Fi, internet validated, about 30 Mbit/s down |
| The phone's own addresses, DNS servers | `LinkProperties`, `NetworkInterface` | Free | `10.0.2.16`, DNS `10.0.2.3` (the emulator's virtual network) |
| Public IP address and rough location | seen by the app's **server** on each request, not read on the phone | the server always sees it | the test website saw each phone's requests |
| Wi-Fi network name (SSID) and nearby Wi-Fi | `WifiManager` | **Ask**: needs location permission, or `NEARBY_WIFI_DEVICES` on Android 13+ | the Wi-Fi scan was tested under "nearby devices": refused without permission, results with it |
| Wi-Fi hardware (MAC) address | `WifiInfo.getMacAddress` | **Blocked**: returns `02:00:00:00:00:00`, and Android uses random addresses per network | not read by the test app |
| Mobile network name | `TelephonyManager.getNetworkOperatorName` | Free | `T-Mobile` (the emulator's built-in test value) |
| Request headers, protocol, round-trip time | the app's own network library | Free | User-Agent `Dalvik/2.1.0 (Linux; U; Android 14; sdk_gphone64_x86_64 …)`, HTTP/1.1, 7–17 ms to the test website |

## Permissions the person must grant

| What | Permission | What the app gets | Limits |
|---|---|---|---|
| Location | `ACCESS_COARSE_LOCATION` / `ACCESS_FINE_LOCATION` | position; the person can choose "approximate" (Android 12+) | background location is a separate, later question (Android 10+) |
| Camera, microphone | `CAMERA`, `RECORD_AUDIO` | photos, video, sound while the app is in use | the green privacy dot shows (Android 12+); blocked in the background |
| Photos and videos | `READ_MEDIA_IMAGES` / `READ_MEDIA_VIDEO` (Android 13+) | the media library | on Android 14 the person can share only selected photos |
| Contacts | `READ_CONTACTS` | the address book | – |
| Notifications | `POST_NOTIFICATIONS` (Android 13+) | permission to show notifications | – |
| Bluetooth and nearby devices | `BLUETOOTH_SCAN`, `BLUETOOTH_CONNECT` (Android 12+) | nearby devices, connecting | – |
| Physical activity, steps | `ACTIVITY_RECOGNITION` (Android 10+) | step counter, walking or still | – |
| Health data | Health Connect, one permission per data type | steps, sleep, heart rate… that the person shares | each type separately |
| Fingerprint or face | `USE_BIOMETRIC` (granted at install) | only **yes or no**: the app never gets the fingerprint itself | – |

Each of these was tested on all five phones twice: refused first, then allowed. The dashboard shows what came back.

## Sensors

| What | Access | Limits |
|---|---|---|
| Accelerometer, gyroscope, magnetometer, light, proximity | Free | from Android 12, limited to 200 readings a second unless the app declares `HIGH_SAMPLING_RATE_SENSORS` |
| Step counter, step detector | **Ask** (`ACTIVITY_RECOGNITION`) | the emulators have none |
| Heart rate (body sensors) | **Ask** (`BODY_SENSORS`) | – |
| List of sensors and their makers | Free | the emulator's sensors are named "Goldfish …", which shows they are emulated |

## Inside the app: touches, scrolling, use

| What | Access | What it cannot see |
|---|---|---|
| Touches in its own screens: position, path, timing, pressure and contact size | Free | touches in other apps. Since Android 12, Android also blocks touches that pass through another app's overlay. |
| Scrolling, screens visited, buttons pressed, typing in its own text fields | Free | the keyboard's own data, or text typed in other apps |
| Its own lifecycle (opened, sent to background, closed) and its crashes | Free | other apps' use: that needs **Special** "usage access" |
| Its own frame timing and smoothness | Free (`FrameMetrics`) | – |
| Playback of its own video and sound | Free | other apps' playback needs **Special** notification access |
| Clipboard | only while the app is in front (Android 10+); Android 12+ shows a "pasted from" notice | the clipboard while in the background |
| Background work | jobs and alarms are allowed but Android delays them; long background work needs a visible notification | starting screens from the background is blocked |
| Remembering the same person or phone | own storage, sign-in, cookies in its web views, Android ID | other apps' storage (each app is sandboxed) |
| Everything on screen in every app | **Special**: an accessibility service the person must enable, which Google Play allows only for real accessibility uses | – |

## Inside a website (Chrome) instead of an app

A website sees much less than an app. It gets the User-Agent and client hints, screen size, language, time zone,
touch support and its own touches and scrolling. It does not see the Android ID, the phone's network details, the
sensor list or contacts. Camera, microphone, location and notifications go through Chrome's own prompt. Chrome's
prompt comes on top of Android's prompt for Chrome itself. Details: [INVENTORY.md](INVENTORY.md).

## Telling devices and activity apart

- **Emulator or physical phone:** an app can read the build fingerprint (`sdk_gphone…`, `userdebug`), the hardware
  name (`ranchu`, `goldfish`), the sensor names, and the Play Integrity result. DeviceLab does not hide any of these.
  Its reports call the phones emulators.
- **Browser or app:** a server can tell them apart by the User-Agent (`Dalvik/…` for the app's own requests, Chrome's
  for the browser) and by what each one can report.
- **Automated, simulated, replayed or human touches:** see [BEHAVIOUR_REPORT.md](BEHAVIOUR_REPORT.md). It is
  measured on the touch research page and compared across the four kinds.
