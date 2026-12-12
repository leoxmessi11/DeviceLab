# The DeviceLab Bridge: real phones on your computer

The bridge is one small program (`Host/devicelab_bridge.py`). It runs on **your own computer**, finds the
phones plugged into it, and lets the DeviceLab app on your iPhone use them safely over your home Wi-Fi.

It needs nothing extra: only Python 3 (already on a Mac and in Ubuntu/WSL) and the phone tools you install below.

What it does:

| Job | How |
|---|---|
| Finds phones | Android: `adb devices`. iPhone and iOS Simulator: Apple's `xcrun` (Mac only). Looks again every 3 seconds. |
| Says what each one really is | physical phone, Android emulator, or iOS Simulator. A virtual phone is always called virtual. |
| Matches the five target phones | by the model code the phone reports (Galaxy S25 Ultra `SM-S938…`, Vivo X200 Pro `V2413`/`V2405A`, Pixel 9 Pro, Xiaomi 15 Ultra `25010PN30…`). |
| Keeps phones apart | every phone has its own address `/d/<serial>/…`. A session started there can only ever open that phone. |
| Notices unplugging | the phone shows as "no longer connected"; its sessions are closed; when it is plugged in again it works again. |
| Screen pictures, system log | `adb` screen capture and log (Android), `simctl` (iOS Simulator). |
| Safety | a secret key on every request, wrong keys are locked out, only your own network is answered, optional encryption (`--tls`) with a certificate check. |
| Emulators | starts and stops Android emulators (up to a limit you set). |
| Real finger input on the iOS Simulator | Apple's XCUITest agent (Mac only). |
| Safari's live event stream | passed on to the app (console messages and page errors). |

## Honest status

* Tested automatically: the bridge's own 59 tests, four Android emulators at once on a test machine with 4 processor
  cores and 16 GB of memory (on a machine with 2 cores and 7.7 GB two ran, and the bridge refused a third for lack
  of memory, as designed; count about 2 GB of free memory and one core each), the iOS Simulator on a test Mac.
* **Not tested: any physical phone.** No handset was ever connected to the test machines. The code paths are
  the same ones Google's `adb` and Apple's tools use for emulators, but until you plug in each phone and see it
  work, treat each of the five phones as *not verified*.

## Setup on Windows (WSL / Ubuntu) for the four Android phones

1. Install Google's Android platform tools (gives you `adb`):
   ```
   sudo apt update && sudo apt install -y android-sdk-platform-tools
   ```
2. On each phone: Settings → About phone → tap **Build number** 7 times. Then Settings → Developer options →
   switch on **USB debugging**. (Xiaomi: also switch on "USB debugging (Security settings)".)
3. Plug the phone in. In **PowerShell as administrator** hand the USB device to Ubuntu:
   ```
   usbipd list
   usbipd bind --busid <BUSID>
   usbipd attach --wsl --busid <BUSID>
   ```
4. In Ubuntu, check the phone is seen. Tap **Allow** on the phone when it asks.
   ```
   adb devices
   ```
5. Get the driver for Chrome that matches the Chrome on your phone (same first number), from Google's
   "Chrome for Testing" page, and unzip it. Example for Chrome 131: a file called `chromedriver`.
6. Start the bridge:
   ```
   cd DeviceLab
   python3 Host/devicelab_bridge.py serve --tls --print-key --chromedriver /path/to/chromedriver
   ```
   It prints three things: the **address**, the **key** and the **certificate check**.
7. Windows only: let your iPhone reach WSL. In PowerShell as administrator (replace the address with the one
   `wsl hostname -I` prints):
   ```
   netsh interface portproxy add v4tov4 listenport=7070 listenaddress=0.0.0.0 connectport=7070 connectaddress=<WSL address>
   netsh advfirewall firewall add rule name="DeviceLab Bridge" dir=in action=allow protocol=TCP localport=7070
   ```
   Then use your Windows computer's Wi-Fi address in the app.
8. In the app: Dashboard → **Phones on my computer…** → type the address, key and certificate check → **Look
   for phones**. Each phone appears with what it really is. Tap **Link** to give it to a device (2 to 5).

To see what the bridge sees without starting it: `python3 Host/devicelab_bridge.py list`

## iPhone 8 (needs a Mac)

Apple only lets a Mac control Safari on an iPhone. On a Mac with Xcode:

1. iPhone: Settings → Safari → Advanced → switch on **Web Inspector** and **Remote Automation**.
2. Plug the iPhone into the Mac, unlock it, tap **Trust**.
3. Once: `sudo safaridriver --enable`
4. `python3 Host/devicelab_bridge.py serve --tls --print-key`

Limits you should know: Apple's tools do not tell the bridge the exact model, so it cannot confirm "this is an
iPhone 8"; it shows the name and iOS version. Apple gives no whole-screen picture of a physical iPhone to the
bridge (use the Safari screenshot). Real finger input (below) works on the Simulator; on a physical iPhone it
would need the agent signed with your Apple developer account, which is not set up and not tested.

## Several Android emulators at once

```
python3 Host/devicelab_bridge.py setup-emulators --count 4        # makes devicelab-2 … devicelab-5
python3 Host/devicelab_bridge.py serve --print-key --max-emulators 4 --chromedriver /path/to/chromedriver
```

The app (or Claude) can then start and stop them. Each emulator is a separate Android system with its own
storage, cookies and Chrome. How many run together depends on your computer: as a rule of thumb one emulator
needs about 2 GB of memory and one processor core. `--max-emulators` sets your limit. The number that really
ran together on the test machine is in `Docs/QA_REPORT.md`.

### The profile's screen on an emulator

`GET /bridge/devices/<serial>/display` returns the screen Android reports (`wm size`, `wm density`).
`POST` with `{"width": 1440, "height": 3120, "density": 600}` sets it, `{"reset": true}` puts the emulator's own
back. This works only on emulators; for a physical phone the bridge answers 409 and changes nothing. The app
does this by itself when a device's real browser starts on an emulator, and resets it when the session ends.

## Real finger input on the iOS Simulator (Mac)

The bridge can tap, type and swipe in the Simulator's Safari the way a finger would, using Apple's own
XCUITest. The first use builds a small agent with Xcode (a few minutes). Nothing to set up: it starts when the
app or Claude first asks.

Three kinds of input exist, and every result says which one was used:

| Label | What it is | What the website sees |
|---|---|---|
| Apple XCUITest (native) | a real touch on the simulator's screen | trusted touch, pointer, click and keyboard events |
| the browser driver's own click and keys | WebDriver input | real events in Chrome and Mac Safari; on the Simulator only part of them arrive |
| a script in the page | a JavaScript click as a fallback | events marked "not trusted" |

Two rules of this mode:

* It cannot run **while** a Safari driver session is open. Safari ignores fingers while its driver holds the
  page (measured). The app closes the driver session first.
* The website is **not told** the visit is automated (there is no driver session, and Safari does not allow
  changing its user agent). So the app only allows it on domains on your authorized list.

## Safari's network list (Mac): the recording proxy

Safari gives its driver no status codes. The bridge can record them from outside the browser:

```
python3 Host/devicelab_bridge.py serve --record-proxy            # recorder on 127.0.0.1:8899
sudo python3 Host/devicelab_bridge.py system-proxy on            # the Mac's web proxy now points at it
sudo python3 Host/devicelab_bridge.py system-proxy off           # switch it off again when you are done
```

- It listens on the Mac itself only (127.0.0.1). The records are given out only with the bridge key (`GET /bridge/traffic`).
- Plain http: method, address, status code, size, redirect target, failures, start and end.
- https is passed on unread (host and timing only). No certificate is installed.
- For a test website on the same Mac use a name: `--proxy-name my-site.test=127.0.0.1`.
- While the Mac's proxy is on, all programs on the Mac send their web traffic through it. Switch it off afterwards.

Details and measurements: [SAFARI_INSPECTION.md](SAFARI_INSPECTION.md).

## All options

`python3 Host/devicelab_bridge.py --help`

Useful ones: `--port`, `--bind <address>`, `--tls`, `--print-key`, `--chromedriver <path>` (repeat for several
Chrome versions), `--appium http://127.0.0.1:4723` (whole-phone control, see `DEVICE_HOST.md`), `--reverse 8765`
(lets the phones reach a website on your computer as `localhost:8765`), `--max-emulators N`.

The key is kept in `~/.devicelab-bridge` (readable only by you). It is never printed unless you ask with
`--print-key`, and never written to the log.
