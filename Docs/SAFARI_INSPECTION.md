# What Safari really lets a test tool see

Measured on GitHub's Mac test machines with Apple's own `safaridriver` (Safari 27.2 on macOS 15.8, and Safari
26.2 in the iOS 26.2 Simulator). The probe program is `Tests/Probe/safari_probe.py`; its raw answers are on the
`ci-results-probe` branch. Nothing here is taken from documentation alone.

## Findings

| Question | Answer |
|---|---|
| Does `safaridriver` have a log like Chrome's (`/se/log`)? | No. |
| Does it have a live event stream (WebDriver BiDi)? | Yes, but hidden. Asking for `webSocketUrl` alone returns only `true`. Adding Safari's own switch `safari:experimentalWebSocketUrl: true` returns a real WebSocket address. |
| Console messages over that stream | **Yes on the iOS Simulator's Safari 26.2**: every `console.*` call, uncaught error and unhandled promise rejection, with level and timestamp, also during the page load. No file, line or stack. On Mac Safari 27.2 the stream connected and accepted the subscription but delivered no events in our runs. |
| Network events over that stream | **No.** The subscription is accepted and no network event is ever sent; network commands answer "domain was not found". |
| Screenshots, extra headers, location or time zone over the stream | No ("unknown command"). |
| Status codes in the page's timing list | No. Safari leaves `responseStatus` out. |
| A script that runs before the page (preload) | Accepted, but it did not run. |
| Driver taps on the Simulator | Touch and pointer events arrive, the `click` does not; typed keys produce no text. Wheel scrolling is "not implemented". |
| Real fingers (XCUITest) on the Simulator | Work fully: trusted touch, click and keyboard input. But **not while a driver session is open** - Safari then ignores them. |

## What DeviceLab does with this

**Console and page errors** come from two real sources, and every line says which:

1. Safari's own event stream, when it connects (covers the page load too).
2. A small recorder that DeviceLab places inside the page once it has loaded. It adds file, line, column and
   stack trace for errors from then on.

An error seen by both is listed once and marked as confirmed by the event stream.

**Network** comes from the browser's own timing list plus the same recorder:

| Information | Page load itself | Script requests (fetch / XHR) after the page loaded |
|---|---|---|
| Address, type, start time, duration, size | yes (timing list) | yes |
| Method | no | yes |
| Status code | **no** (Safari hides it) | yes |
| Failure and its reason | no | yes |
| Redirect | that it happened and where it ended; not the code | first and last address; not the code |
| Still under way | no | yes |

Images, styles and scripts that fail after the page has loaded are listed as failed, without a reason.

So Safari network inspection stays **PARTLY** - by Apple's design, not for lack of trying - and the report
says exactly which parts are missing. Chrome keeps its full DevTools log.

The recorder only watches: every call is passed on unchanged. It is visible to the page (the page could notice
that `fetch` was wrapped), which is fine for testing your own site and is stated here so nobody is surprised.

## The way around it: a recording proxy on the Mac (added 12 December 2026)

Safari will not tell its driver the status codes. But Safari still has to **send** every request somewhere,
and macOS lets you put a proxy in the way. So the DeviceLab Bridge can now run a small recording proxy:

1. Start the bridge with the recorder: `python3 Host/devicelab_bridge.py serve --record-proxy`
2. Point the Mac's web proxy at it: `sudo python3 Host/devicelab_bridge.py system-proxy on`
3. Use Safari (on the Mac or in the iOS Simulator) from the app as before. The network list now names
   "the recording proxy" as its source.
4. When you are done: `sudo python3 Host/devicelab_bridge.py system-proxy off`

What the proxy adds, for plain **http** pages (measured on GitHub's Macs, Mac Safari and iOS Simulator Safari):

| Information | Without the proxy | With the proxy |
|---|---|---|
| Status code of the page itself | no | **yes** |
| Redirect of the page load: code and target | no code | **yes** (302 and where it led) |
| Missing file during the page load (404) | no | **yes** |
| Method of every request | only script requests | **yes** |
| A request that could not be delivered | only script requests | **yes**, with the reason |
| Still under way | page recorder | page recorder (the proxy lists a request when it finishes) |

What it does **not** do, and why:

- **https stays closed.** The proxy passes encrypted connections on unread. It knows the host, the start
  and the end, not the address path or the status code. Reading https would mean installing a certificate that
  lets a program read all encrypted traffic of the Mac. DeviceLab does not do that. For https pages the list
  falls back to Safari's own page records.
- **Requests to the Mac itself** (localhost, 127.0.0.1) never go through a proxy. Give a test website on the Mac
  a name instead: `--proxy-name my-site.test=127.0.0.1`, then open `http://my-site.test:8000`.
- **Everything on the Mac uses the same proxy setting** while it is on. The app lists only requests for the
  hosts of the tested page. The records stay in the bridge's memory and are given out only with the bridge key.
- The proxy changes nothing in the requests: no header is added or removed (checked against the website's own record).
- The simulator tunnels even plain http through `CONNECT`; the proxy reads plain http inside such a tunnel.

A dead end that was also tried: the simulator's own Web Inspector socket (`com.apple.webinspectord_sim.socket`).
A client that speaks its message format connected, and the socket sent nothing back: no applications, no pages.
The probe is kept in `Tests/Probe/webinspector_probe.py`.
