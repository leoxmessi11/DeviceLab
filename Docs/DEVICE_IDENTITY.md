# Device Identity Simulation and Compatibility Testing Mode

Each of the five devices carries a **phone profile** (Samsung, vivo, Google Pixel, Xiaomi, OnePlus, iPhone, or
your own values). This page says exactly what a website gets from that profile, what it does not get, and how
to move the same profile onto a real Android engine.

Short version:

- The built-in browser is **Apple WebKit on your iPhone**. Apple allows nothing else in an iPhone app.
- DeviceLab **simulates** the parts of a phone that can honestly be simulated there (user agent, screen,
  viewport, pixel ratio for scripts, platform name, language, time zone, position).
- It does **not** fake the parts that would need Chrome's engine. WebKit is never reported as Android Chrome.
- Simulation works **only** on sites you authorized and on test addresses of your own computer or network.
- A simulated device is **never** called a physical phone.

## 1. Device profiles

Device settings → **Device profile**.

- **Ready-made:** iPhone 8, Samsung Galaxy S25 Ultra, vivo X200 Pro, Google Pixel 9 Pro, Xiaomi 15 Ultra (the five
  standard devices), plus Samsung Galaxy S24, Samsung Galaxy A55 5G, vivo V40, Google Pixel 8, Google Pixel 7,
  Xiaomi 14 and OnePlus 13.
- **Your own:** open "Change the profile's values" and type the maker, model, model code, viewport, pixel ratio and
  screen size. The app refuses values that make no sense (for example a viewport 50 pixels wide).
- Screen sizes are the makers' published figures. Every Android **viewport is an estimate** (screen pixels ÷
  pixel ratio) and is marked "(est.)".
- Claude can switch profiles too ("make device 3 a Pixel 8"): tool `configure_devices`, field `device_profile`.

Code: `Sources/DeviceLab/Models/DeviceCatalog.swift` (`profileLibrary`, `DeviceSpec.problem`).

## 2. What is set in the browser (built-in WebKit)

| Property | What the website gets | How |
|---|---|---|
| User agent (request header and `navigator.userAgent`) | the profile's, ending with the DeviceLab test tag | web view setting |
| `navigator.platform`, `navigator.vendor` | the profile's (`Linux armv81`, `Google Inc.` for Android) | script before the page's scripts |
| Viewport (layout width and height) | the profile's | the web view really has that size |
| `screen.width/height`, `screen.orientation` | the profile's | script |
| `devicePixelRatio`, `matchMedia()` resolution queries | the profile's | script |
| Language (`navigator.language`, `Accept-Language` of page loads and script requests) | the profile's location | script and request header |
| Time zone (`Date`, `Intl`) | the profile's location | script |
| Position (`navigator.geolocation`) | the configured test coordinates | script, always labelled simulated |
| Touch | real touch events of your iPhone | nothing changed: a phone profile is a touch device too |

## 3. What is NOT simulated

**Real values of your iPhone** (left alone):

- Pixel density for style sheets (CSS `@media (resolution)`, `image-set()`): iOS has no setting for it.
- Language of images, style sheets and form posts: WebKit sends those itself.
- The operating system underneath: fonts, emoji, form controls, keyboard, scrolling.
- Graphics chip, canvas and WebGL output. DeviceLab does not alter drawing.
- Processor, memory, battery, sensors.
- IP address and network (an optional proxy route is a separate, visible setting).

**Needs a real Android browser engine** (not simulated, not faked):

- The engine itself: Chrome's Blink and V8. Pages run in WebKit, with WebKit's features, bugs and speed.
- Chrome-only objects: `window.chrome`, `navigator.userAgentData`, WebUSB, Web Bluetooth and so on. DeviceLab
  does not create imitation objects: that would be a fake fingerprint, and code using them would still fail.
- User-agent client hints (`Sec-CH-UA…` headers): only Chromium sends them.
- The connection fingerprint (TLS, HTTP/2, HTTP/3): made by Apple's network code, below the browser.
- Android system features: intents, Play Services, Android WebView.

A website that looks closely can therefore tell that an "Android" profile in the built-in browser is WebKit.
That is by design: the user agent's tag already says "emulated-device", and the app says the same everywhere.

The full list for any device, with the reasons: Device settings → Device identity simulation → **What is simulated
and what is not**. Claude reads the same list with the tool `identity_report`. Test reports end with a
"Device identity" section built from it.

Code: `Sources/DeviceLab/Models/DeviceIdentity.swift` (`IdentityPlan`).

## 4. Where simulation is allowed

A profile is shown only to:

- sites on your **authorized-domains list** (Privacy → Authorized domains: sites you own or have permission to
  test), including their subdomains, and
- **controlled test addresses**: `localhost`, names ending in `.localhost`, `.test` or `.local`, and private
  network addresses (`127.x`, `10.x`, `172.16–31.x`, `192.168.x`, `169.254.x`, private IPv6).

On any other website the device still opens the page (drawn at the profile's width and height, so you can look
at the layout), but:

- the request carries **your iPhone's own WebKit user agent** plus the tag
  `DeviceLab-Test/1.0 (+automated-testing; own-engine; device N)`,
- no script values are changed, no language header is added,
- a banner above the page says so, and the page itself can read `window.__deviceLab.identitySimulation === false`.

Adding or removing a site on the authorized list takes effect at the next page load, in every open tab.
Each device also has its own switch (**Simulate this profile for websites**).

The "Chrome with this device's profile" real browser (Chrome's device mode on your computer) follows the same
rule: it refuses to open a site outside the scope.

Known edge: when you go Back or Forward to a page, or a form posts to another site, WebKit sends that one
request with the user agent that was set before. The right one is used from the next request on. Both carry
the DeviceLab test tag.

Code: `IdentityScope` in `DeviceIdentity.swift`, `BrowserTab.pageProfile(for:)`, `WebScripts.emulationShim`.

## 5. Labels

- User agent tag: `emulated-device` when a profile is simulated, `own-engine` when nothing is, `real-browser`
  for a genuine remote browser. It cannot be switched off (the only exception is a site whose owner verified it
  and allowed it; that site gets the `X-DeviceLab-Test` header instead).
- Every screen that shows a device says "Emulated device".
- "What websites see" measures the values inside the page and marks each as matching, differing or a platform limit.
- Reports: "Simulated device profile …: the page ran in Apple WebKit on this iPhone, not in Android Chrome and
  not on the physical phone."

## 6. Moving to real Android (nothing to rewrite)

A profile does not depend on where the page runs. The app already drives five kinds of real backends through
the same code (`RealSession`, `PhoneSession`, the DeviceLab Bridge), and names each one for what it is:

| Backend | Engine | Android engine real? | Physical? | What you need |
|---|---|---|---|---|
| Built-in browser | Apple WebKit | no | no | nothing |
| Chrome on a computer, device mode | genuine Chrome (Blink), phone simulated by Chrome itself | no (desktop Chrome) | no | ChromeDriver on your computer; Device settings → Real browser engine |
| Android emulator | genuine Chrome for Android on genuine Android | **yes** | no (virtual phone) | a computer; `python3 Host/devicelab_bridge.py setup-emulators`, start the bridge, pick the emulator under Bridge |
| Physical Android phone | the phone's own | **yes** | **yes** | the phone on USB with USB debugging, the bridge running, pick the phone under Bridge |
| iOS Simulator / physical iPhone | genuine Safari | no | simulator: no; iPhone: yes | a Mac with Xcode and the bridge |

**The profile's screen on an emulator.** When a device's real browser runs on an Android emulator through the
bridge, the bridge first sets the emulator's own screen to the profile's pixels and density (`wm size`,
`wm density`; for example Galaxy S25 Ultra: 1440 × 3120 px at density 600, which Chrome sees as a 384 × 832 screen
at pixel ratio 3.75). Chrome then lays pages out at the profile's real size with its genuine engine. The app lists
this under "applied", with Android's own read-back, and calls it a setting of the virtual phone, not a physical
panel. The emulator's own screen comes back when the session ends. A physical phone is never changed: the bridge
refuses (its screen is already genuine). Touch on Android is always Chrome's own (coarse pointer, touch events).

An emulator reports itself as an emulator (`sdk_gphone`), never as the profile's phone. A physical phone counts
as the profile's model only if the phone itself reports that model. Setup steps: [BRIDGE.md](BRIDGE.md).

Status of these backends in testing: emulators (four at once), the iOS Simulator and Mac Safari are tested
automatically. **No physical phone has been connected yet**, so none is verified.

## 7. What iOS does not allow, in one list

1. Another browser engine inside an app (Blink, Gecko): forbidden outside the EU's special browser entitlement.
2. Changing the pixel density style sheets see.
3. Changing request headers of images, style sheets and form posts.
4. Changing the TLS or HTTP/2 handshake.
5. Running Android code.

DeviceLab does not work around any of these. Where the real thing is needed, it connects to the real thing.

## Tests

`Tests/AndroidLab` (Linux, Google's Android emulator, genuine Chrome for Android): for each of the four Android
devices the profile, what Android reports and what Chrome itself measures (screen size, pixel ratio,
`device-width` media query), Chrome's own touch features, and a real finger tap and swipe through Android's own
input on a web page, with the website recording that the events were real touches (`isTrusted`, pointer type
`touch`).

`Tests/DeviceLabTests/QAIdentityTests.swift` (inside the real app on the iOS Simulator): the scope rule in the
app and in the page script, the profile library, the plan, and on a real page what the test website **received**:
profile on an authorized address, the iPhone's own identity on a site that is not authorized, and the switch
between the two when a site is added to or removed from the list.
