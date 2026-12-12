# What websites and mobile apps can observe: a technical inventory

This inventory lists what a **website** (in a mobile browser) and an **ordinary mobile app** (Android or iPhone) can
legitimately learn about a visitor or user, through which interface, behind which permission, and where DeviceLab
measures it. "Measured" points to the real test that reads it:

- **Inspect page**: `/inspect` on the DeviceLab test website (`Tests/Fixture/inspect_page.py`), opened in Chrome on
  each Android system by the native lab, and in any browser by a person.
- **Server log**: what the test website itself records per device (`/report?d=<device>`).
- **Native app**: the DeviceLab Probe Android app (`Android/Probe`), run on each Android system by the native lab
  (`Tests/NativeLab/native_lab.py`).
- **iPhone app**: the DeviceLab iPhone app's own signal checks (see `Docs/DEVICE_IDENTITY.md`).

What is **not** done here, on purpose: no fingerprint is changed or hidden, no automation is concealed, no person is
imitated, and no other app's private data is read. Values set by the lab (screen, language, time zone, location,
sensor values, battery) are set through Android's own settings or the emulator's own controls and are always reported
as set by the lab.

Legend: **W** = a website can read it, **A** = a native app can read it, **S** = only the server sees it.

## A. Network and IP information

| Signal | Who | How | Permission | Notes | Measured |
|---|---|---|---|---|---|
| Public IP address | S | The address of the TCP connection that reaches the server | none | The server sees the last address before it: a NAT, carrier, VPN or proxy. A page or app cannot read its own public IP without asking an outside server. DeviceLab does not contact outside IP services. | Server log (`client_ips`), native app (`server_saw.client_ip`) |
| Private IP addresses | A (W: no) | Android `LinkProperties.getLinkAddresses()` | `ACCESS_NETWORK_STATE` | Websites lost this: WebRTC now shows `*.local` names instead of private addresses. | Native app (`device_addresses`), Inspect page (`webrtc.candidates`) |
| IPv4 / IPv6 | S, A | Connection address family; `LinkAddress` list | as above | | Server log, native app |
| ISP, network provider, ASN | S | Looked up from the public IP in a registry (whois/ASN databases) | none | Not done by DeviceLab (it would need an outside database). The mobile network name is readable by apps. | Native app (`mobile_network_name`) |
| Approximate location from IP | S | IP geolocation databases | none | City-level at best, often wrong. Not done by DeviceLab. | — |
| Network type (Wi-Fi, cellular, Ethernet, VPN) | A, W (partly) | Android `NetworkCapabilities` transports; Chrome `navigator.connection.type` (often null) | `ACCESS_NETWORK_STATE` | Chrome gives `effectiveType` (4g/3g...), not the real link type, on most pages. | Native app (`transports`), Inspect page (`network.connection`) |
| Connection quality, bandwidth | A, W | `getLinkDownstreamBandwidthKbps`; `navigator.connection.downlink/rtt` | as above | Chrome rounds these values on purpose. | Native app, Inspect page |
| Latency | A, W, S | Timed round trips | none | | Native app (`server_round_trips_ms`), Inspect page (`ttfbMs`) |
| DNS servers | A | `LinkProperties.getDnsServers()`, private DNS on/off | as above | Websites cannot read DNS settings. | Native app (`dns_servers`, `private_dns`) |
| HTTP request headers | S | Every request: User-Agent, Accept-Language, Client Hints, cookies, referrer | none | The full header list per request is kept. | Server log (`headers`), native app (`server_saw.headers`) |
| TLS characteristics (cipher suites, extensions, JA3/JA4) | S | Seen during the TLS handshake | none | The DeviceLab test website speaks plain HTTP on the test machine, so there is no TLS to observe; this is stated in every report (`tls`). | Not measured (no TLS) |
| HTTP protocol version | S, W | Request line; `PerformanceNavigationTiming.nextHopProtocol` | none | | Server log (`http_version`), Inspect page (`httpProtocol`) |
| WebRTC | W | ICE candidates from `RTCPeerConnection` | none | Without a STUN server only host candidates appear (mDNS names). DeviceLab uses no STUN server. | Inspect page (`webrtc`) |
| Proxy and VPN indicators | A, S (partly) | `TRANSPORT_VPN`; server-side: headers like `Via`, address lists | none | A website cannot see a VPN directly. | Native app (`transports`), server log (headers) |
| Request timing, stability, session continuity | S, W, A | Timestamps of requests; cookies; app's own session id | none | | Server log (`paths`, times), Inspect page (`earlierVisitCookie`), native app (`session`) |

## B. Device information

| Signal | Who | How | Permission | Notes | Measured |
|---|---|---|---|---|---|
| Manufacturer, model | A, W (partly) | Android `Build.MANUFACTURER/MODEL`; Chrome: Client Hint `model` (high entropy), reduced User-Agent | none | Chrome's User-Agent no longer carries the real model on new versions ("K"); the model is in a high-entropy Client Hint. On iPhone, apps get only "iPhone" plus a code; Safari gives no model. | Native app (`device`), Inspect page (`clientHintsHigh.model`) |
| Operating system and version | A, W | `Build.VERSION`; User-Agent; Client Hint `platformVersion` | none | | Native app, Inspect page (`os`) |
| CPU architecture | A, W (partly) | `Build.SUPPORTED_ABIS`; Client Hint `architecture`/`bitness` | none | | Native app (`abis`), Inspect page |
| CPU cores, hardware details | A, W | `availableProcessors`; `navigator.hardwareConcurrency`; `Build.SOC_*` | none | | Native app, Inspect page |
| Memory | A, W | `ActivityManager.MemoryInfo`; `navigator.deviceMemory` (rounded, Chrome only) | none | | Native app (`memory_total_mb`), Inspect page (`deviceMemory`) |
| GPU | A, W | OpenGL `GL_RENDERER`; WebGL `UNMASKED_RENDERER_WEBGL` | none | On emulators this is Google's software renderer (SwiftShader), which itself shows a virtual device. | Native app (`gpu`), Inspect page (`webgl`) |
| Screen resolution, viewport, pixel density | A, W | `WindowMetrics`, `DisplayMetrics`; `screen.*`, `innerWidth`, `devicePixelRatio` | none | | Native app (`display`), Inspect page (`screen`) |
| Touchscreen capabilities | A, W | `FEATURE_TOUCHSCREEN_MULTITOUCH`; `maxTouchPoints`, `ontouchstart`, `(pointer: coarse)` | none | | Native app (`features`), Inspect page (`screen`) |
| Orientation | A, W | `Configuration.orientation`; `screen.orientation.type` | none | | Native app (`display`, lifecycle), Inspect page |
| Battery | A, W (Chrome only) | `BatteryManager`; `navigator.getBattery()` | none | Safari and Firefox removed the battery API. | Native app (`battery_percent`), Inspect page (`battery`) |
| Storage size | A, W | `StatFs`; `navigator.storage.estimate()` (quota, not disk) | none | | Native app, Inspect page (`quotaMB`) |
| Available system APIs | A, W | `PackageManager.hasSystemFeature`; feature detection | none | | Native app (`features`), Inspect page (`apis`) |
| Hardware sensors | A, W (partly) | `SensorManager.getSensorList`; `DeviceMotionEvent`, Generic Sensor API | see E | | Native app (`sensors.all_sensors`), Inspect page (`sensors`) |
| Emulator or physical device | A, W (partly) | `Build.HARDWARE` = `ranchu`, `sdk_gphone` product; GPU renderer name | none | DeviceLab reports this openly and never hides it. | Native app (`environment`) |

## C. Browser fingerprinting

| Signal | Who | How | Notes | Measured |
|---|---|---|---|---|
| User-Agent | W, S | `navigator.userAgent`, request header | Chrome reduces it; Safari freezes most of it. | Inspect page, server log |
| Client Hints | W, S | `navigator.userAgentData` (+ high-entropy values); `Sec-CH-UA*` headers | Chrome/Edge only; Safari and Firefox have none. | Inspect page (`clientHints`, `clientHintsHigh`) |
| Browser name, version, engine | W | User-Agent, Client Hints, engine-specific features | On iPhone every browser uses WebKit (Apple's rule), whatever its name. | Inspect page (`engine`, `engineEvidence`) |
| Navigator properties | W | `platform`, `vendor`, `languages`, `webdriver`, `doNotTrack`, `globalPrivacyControl`, `pdfViewerEnabled` | `webdriver` is true under automation, and DeviceLab leaves it that way. | Inspect page (`browser`) |
| Canvas | W | Hash of a drawn canvas | Differs by GPU, fonts and engine. | Inspect page (`canvas.hash`) |
| WebGL | W | Vendor, renderer, extensions, limits | | Inspect page (`webgl`) |
| AudioContext | W | Sum or hash of an offline-rendered signal | | Inspect page (`audio`) |
| Fonts | W | Width measurement against fallback fonts | Maker fonts (SamsungOne, MiSans, vivo Sans) appear only on those makers' phones. | Inspect page (`fonts`) |
| CSS capabilities | W | `CSS.supports`, media queries | | Inspect page (`css`) |
| JavaScript APIs | W | Feature detection | | Inspect page (`apis`) |
| Storage behaviour | W | Cookies, localStorage, sessionStorage, IndexedDB, Cache API, service workers, quota, persistence | | Inspect page (`storage`, round trips) |
| Permission states | W | `navigator.permissions.query` | Shows prompt/granted/denied, without asking. | Inspect page (`permissions`) |
| Media capabilities | W | `mediaCapabilities.decodingInfo`, `enumerateDevices` (labels hidden until permission) | | Inspect page (`media`) |

## D. Human interaction and movement

| Signal | Who | How | Notes | Measured |
|---|---|---|---|---|
| Touch-down, touch-up, trajectories, tap duration and position, swipe gestures | W, A | Pointer and touch events; Android `MotionEvent` (with history points) | | Inspect page recorder, native app touch pad |
| Pressure, contact size, tool type | A (W partly) | `MotionEvent.getPressure/getSize/getToolType`; `PointerEvent.pressure` | | Native app (`points`), Inspect page |
| Input source | A | `MotionEvent.getDevice()`: a virtual device or none = sent by software; a touchscreen driver = hardware path | The app cannot tell a finger from an event written into the driver. DeviceLab marks such touches "touchscreen, origin not proven", never "human". | Native app (`origin`, `origin_text`) |
| Trusted vs script-made events | W | `Event.isTrusted` | Script-made events are `isTrusted: false` and are labelled "simulated". Real input from automation (WebDriver) is trusted, but `navigator.webdriver` is true, so it is labelled "automation". | Inspect page (`origin`) |
| Scroll direction and speed, pauses | W, A | Scroll events with timestamps | | Inspect page (`scroll`) |
| Mouse and pointer movement | W | Pointer events (`pointerType` mouse/pen/touch) | | Inspect page |
| Keyboard events and typing cadence | W, A | `keydown` timestamps (key values are not stored, only "char" or the key name) | | Inspect page (`typing`) |
| Focus changes, page lifecycle | W, A | `focus`/`blur`, `visibilitychange`, `pagehide`/`pageshow`; Android activity callbacks | | Inspect page (`page_lifecycle`), native app (`lifecycle`) |
| Navigation sequences, interaction frequency, session duration | S, W, A | Request order and times; event counts | | Server log (`paths`), native app |

How DeviceLab separates the four kinds of interaction:

1. **Genuine human interaction**: only a person touching a physical phone. Not available in this lab (no person, no
   physical phone). Always reported as NOT TESTED; never produced by software.
2. **Scripted testing**: the lab sends touches with `adb input` (app sees "injected") or WebDriver actions (website sees
   "automation"). The lab labels them scripted.
3. **Simulated interaction**: events made by a page script (`dispatchEvent`), which the website sees as `isTrusted: false`;
   and touches written straight into the emulator's touchscreen driver (`sendevent`), labelled by the lab as scripted at
   driver level.
4. **Recorded interaction replay**: the lab replays a recorded gesture (its path and timing) through the driver and labels
   it a replay.

## E. Mobile sensors

| Sensor | Android app | Website (Chrome) | iPhone app | Notes | Measured |
|---|---|---|---|---|---|
| Accelerometer, gyroscope, magnetometer | `SensorManager`, no permission (rate-limited above 200 Hz without `HIGH_SAMPLING_RATE_SENSORS`) | `DeviceMotionEvent`, Generic Sensor API (secure pages; permission policy) | Core Motion, no prompt (motion-and-fitness prompt for pedometer) | Emulator sensors are virtual; the lab sets values and checks the app reads them. | Native app, Inspect page |
| GPS / location | `LocationManager`, `ACCESS_FINE/COARSE_LOCATION` prompt | `navigator.geolocation`, browser prompt | Core Location prompt | Android marks injected positions as mock where it can. | Native app (`location`), Inspect page (`geolocation`) |
| Device orientation | Rotation vector sensor; `Configuration` | `DeviceOrientationEvent` | Core Motion | | Native app, Inspect page |
| Camera | Camera2, `CAMERA` prompt | `getUserMedia` prompt | AVFoundation prompt | The emulator camera is a generated test scene. | Native app (`camera`, saved picture) |
| Microphone | `AudioRecord`, `RECORD_AUDIO` prompt | `getUserMedia` prompt | AVAudioSession prompt | The lab emulators have no sound coming in: recordings are silence and reported so. | Native app (`microphone`) |
| Proximity, ambient light | `SensorManager`, no permission | Not on the web (AmbientLightSensor is behind a flag) | Proximity monitoring only; no light API | | Native app |
| Biometrics | `BiometricManager`/`BiometricPrompt`, `USE_BIOMETRIC` | WebAuthn (passkeys), with a person | LocalAuthentication | An app learns only "passed" or "failed", never the fingerprint. | Native app (`biometric`) |
| Battery | `BatteryManager` | Chrome `getBattery()` | `UIDevice` battery level | | Native app, Inspect page |

## F. Permissions used by ordinary apps (social media, health)

What each permission allows and what the app actually gets. "Returned in DeviceLab" is what the native app's test reads.

| Permission | Android | iPhone | What the app gets | Returned in DeviceLab |
|---|---|---|---|---|
| Camera | `CAMERA` (prompt) | `NSCameraUsageDescription` (prompt) | Live frames; photos it takes | One JPEG frame, size and mean brightness |
| Microphone | `RECORD_AUDIO` (prompt) | `NSMicrophoneUsageDescription` | Live audio | Sample count, loudness (RMS, peak) |
| Photos | `READ_MEDIA_IMAGES` (prompt; Android 14 can limit to selected photos) | Photos (full or limited; picker needs no permission) | The photos allowed | Count, the lab's test photo read back |
| Location | `ACCESS_FINE/COARSE_LOCATION` (prompt; background is separate) | When-in-use / always | Coordinates, accuracy | Coordinates, accuracy, mock flag |
| Contacts | `READ/WRITE_CONTACTS` (prompt) | Contacts (full or limited on iOS 18) | Names, numbers, emails | Only a test contact the app writes and reads back |
| Notifications | `POST_NOTIFICATIONS` (prompt, Android 13+) | Notifications prompt | Right to show notifications | A test notification, checked as shown |
| Clipboard | no permission; Android shows a "copied" notice and blocks background reads | paste prompt on iOS 16+ | Text the person copied | The app's own test text, round trip |
| Motion sensors / physical activity | sensors: none; `ACTIVITY_RECOGNITION` for steps/activity | Motion & Fitness prompt | Sensor values, steps, activity type | Sensor values, step counter if present |
| Bluetooth | `BLUETOOTH_CONNECT` (prompt) | Bluetooth prompt | Adapter state, paired devices | Adapter name, state, paired count |
| Nearby devices | `BLUETOOTH_SCAN`, `NEARBY_WIFI_DEVICES` (prompt) | Local network prompt | Devices and networks nearby | Wi-Fi networks and Bluetooth devices seen |
| Files | app's own files: none; Downloads (MediaStore): none; other files: system picker | Files picker | Its own files; files a person picks | Private file and Downloads file round trips |
| Background activity | JobScheduler/WorkManager, no permission; Android decides when | Background App Refresh | Code running later | A job run by Android's scheduler, with the app's state |
| Health data | Health Connect: `android.permission.health.*` (Health Connect screen) | HealthKit (per-type sheet) | Records per type: steps, exercise, sleep, heart rate | Test records written and read back (steps, heart rate, sleep, exercise) |
| Wearables | Through Health Connect or a maker's SDK | Through HealthKit/WatchConnectivity | Data the wearable's app shares | Not tested (no wearable) |

Rules DeviceLab keeps: Android's own permission prompts are always used (the lab only taps them, and says so);
a permission is PASS only when the function was used and returned real data; no other app's private data is read.
