"""The /inspect page of the DeviceLab test website: everything a website can legitimately read about a visitor's
browser and device, plus an interaction recorder. Results are posted to /collect?d=<device>&kind=... and the
server keeps them per device (see /report?d=<device>).

The interaction recorder labels every gesture honestly:
  - isTrusted false            -> "simulated": made by a page script, not real input.
  - isTrusted true + webdriver -> "automation": real browser input in a browser that says it is controlled by automation.
  - isTrusted true otherwise   -> "browser input, origin not proven": a person, an OS-level injection and remote
                                  debugging look the same to a website. It is never labelled "human".
"""

INSPECT_JS = r"""
<script>
const Q = new URLSearchParams(location.search);
const D = Q.get('d') || '?';
const T0 = performance.now();
function post(kind, data) {
  const body = JSON.stringify(Object.assign({d: D, kind: kind, at: Date.now()}, data));
  return fetch('/collect?d=' + encodeURIComponent(D) + '&kind=' + kind, {method: 'POST', headers: {'content-type': 'application/json'}, body: body, keepalive: true});
}
async function sha(text) {
  try { const b = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)); return Array.from(new Uint8Array(b)).slice(0, 12).map(x => x.toString(16).padStart(2, '0')).join(''); }
  catch (e) { return 'unavailable: ' + e; }
}
function timeout(p, ms, v) { return Promise.race([p, new Promise(ok => setTimeout(() => ok(v), ms))]); }
async function safe(f) { try { return await f(); } catch (e) { return {error: String(e && e.message || e)}; } }

async function inspect() {
  const r = {href: location.href, secureContext: isSecureContext};
  r.browser = await safe(async () => {
    const o = {userAgent: navigator.userAgent, appVersion: navigator.appVersion, platform: navigator.platform, vendor: navigator.vendor,
      language: navigator.language, languages: navigator.languages, cookieEnabled: navigator.cookieEnabled, doNotTrack: navigator.doNotTrack,
      webdriver: navigator.webdriver === true, pdfViewerEnabled: navigator.pdfViewerEnabled, hardwareConcurrency: navigator.hardwareConcurrency || null,
      deviceMemory: navigator.deviceMemory || null, maxTouchPoints: navigator.maxTouchPoints, onLine: navigator.onLine,
      globalPrivacyControl: navigator.globalPrivacyControl === undefined ? null : navigator.globalPrivacyControl};
    if (navigator.userAgentData) {
      o.clientHints = {brands: navigator.userAgentData.brands, mobile: navigator.userAgentData.mobile, platform: navigator.userAgentData.platform};
      o.clientHintsHigh = await safe(() => navigator.userAgentData.getHighEntropyValues(['architecture', 'bitness', 'model', 'platformVersion', 'fullVersionList', 'wow64', 'formFactors']));
    } else o.clientHints = null;
    const ua = navigator.userAgent;
    o.engine = /Firefox\//.test(ua) ? 'Gecko' : (/Chrome\/|Chromium\/|CriOS/.test(ua) && !/CriOS|FxiOS|EdgiOS/.test(ua) ? 'Blink' : (/AppleWebKit/.test(ua) ? 'WebKit' : 'unknown'));
    o.engineEvidence = {chromeObject: typeof window.chrome !== 'undefined', webkitCSS: CSS.supports('-webkit-touch-callout', 'none'), mozCSS: CSS.supports('-moz-appearance', 'none')};
    o.os = /Android ([0-9.]+)/.test(ua) ? 'Android ' + RegExp.$1 : /iPhone OS ([0-9_]+)/.test(ua) ? 'iOS ' + RegExp.$1.replace(/_/g, '.') : /Windows NT/.test(ua) ? 'Windows' : /Mac OS X/.test(ua) ? 'macOS' : /Linux/.test(ua) ? 'Linux' : 'unknown';
    return o;
  });
  r.screen = {width: screen.width, height: screen.height, availWidth: screen.availWidth, availHeight: screen.availHeight, colorDepth: screen.colorDepth,
    devicePixelRatio: devicePixelRatio, innerWidth: innerWidth, innerHeight: innerHeight, orientation: screen.orientation ? screen.orientation.type : null,
    pointer: matchMedia('(pointer: coarse)').matches ? 'coarse' : (matchMedia('(pointer: fine)').matches ? 'fine' : 'none'),
    hover: matchMedia('(hover: hover)').matches, touchEvents: 'ontouchstart' in window, prefersDark: matchMedia('(prefers-color-scheme: dark)').matches,
    reducedMotion: matchMedia('(prefers-reduced-motion: reduce)').matches};
  r.time = {timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone, offsetMin: new Date().getTimezoneOffset(), locale: Intl.DateTimeFormat().resolvedOptions().locale, date: new Date().toString()};
  r.canvas = await safe(async () => {
    const c = document.createElement('canvas'); c.width = 240; c.height = 60; const x = c.getContext('2d');
    x.textBaseline = 'top'; x.font = '16px Arial'; x.fillStyle = '#f60'; x.fillRect(100, 1, 62, 20); x.fillStyle = '#069';
    x.fillText('DeviceLab canvas test ☺', 2, 15); x.fillStyle = 'rgba(102,204,0,0.7)'; x.fillText('DeviceLab canvas test', 4, 30);
    return {hash: await sha(c.toDataURL())};
  });
  r.webgl = await safe(() => {
    const g = document.createElement('canvas').getContext('webgl'); if (!g) return {available: false};
    const i = g.getExtension('WEBGL_debug_renderer_info');
    return {available: true, vendor: g.getParameter(g.VENDOR), renderer: g.getParameter(g.RENDERER),
      unmaskedVendor: i ? g.getParameter(i.UNMASKED_VENDOR_WEBGL) : null, unmaskedRenderer: i ? g.getParameter(i.UNMASKED_RENDERER_WEBGL) : null,
      version: g.getParameter(g.VERSION), extensions: (g.getSupportedExtensions() || []).length, maxTexture: g.getParameter(g.MAX_TEXTURE_SIZE)};
  });
  r.audio = await safe(async () => {
    const A = window.OfflineAudioContext || window.webkitOfflineAudioContext; if (!A) return {available: false};
    const ctx = new A(1, 5000, 44100); const o = ctx.createOscillator(); o.type = 'triangle'; o.frequency.value = 10000;
    const comp = ctx.createDynamicsCompressor(); o.connect(comp); comp.connect(ctx.destination); o.start(0);
    const buf = await timeout(ctx.startRendering(), 3000, null); if (!buf) return {available: true, rendered: false};
    const d = buf.getChannelData(0); let s = 0; for (let k = 4500; k < 5000; k++) s += Math.abs(d[k]);
    return {available: true, sampleRate: 44100, sum: Number(s.toFixed(6)), hash: await sha(String(s))};
  });
  r.fonts = await safe(() => {
    const test = ['Arial', 'Roboto', 'Noto Sans', 'Helvetica', 'Times New Roman', 'Courier New', 'Georgia', 'Verdana', 'SamsungOne', 'MiSans', 'vivo Sans', 'Google Sans', 'Noto Sans CJK SC', 'Droid Sans'];
    const c = document.createElement('canvas').getContext('2d'); const w = f => { c.font = '32px ' + f; return c.measureText('mmmmmmmmmlli10').width; };
    const base = {monospace: w('monospace'), serif: w('serif'), 'sans-serif': w('sans-serif')};
    return {found: test.filter(f => Object.keys(base).some(b => w("'" + f + "'," + b) !== base[b])), tested: test.length};
  });
  r.css = {grid: CSS.supports('display', 'grid'), container: CSS.supports('container-type', 'inline-size'), has: CSS.supports('selector(:has(a))'),
    backdrop: CSS.supports('backdrop-filter', 'blur(2px)') || CSS.supports('-webkit-backdrop-filter', 'blur(2px)'), subgrid: CSS.supports('grid-template-columns', 'subgrid'),
    dvh: CSS.supports('height', '100dvh'), p3: matchMedia('(color-gamut: p3)').matches};
  const apis = ['serviceWorker', 'bluetooth', 'usb', 'serial', 'hid', 'nfc', 'xr', 'gpu', 'wakeLock', 'share', 'clipboard', 'credentials', 'storage', 'locks', 'mediaDevices', 'geolocation', 'permissions', 'getBattery', 'vibrate', 'connection', 'userActivation', 'virtualKeyboard', 'contacts'];
  r.apis = {navigator: apis.filter(a => a in navigator), missing: apis.filter(a => !(a in navigator)),
    window: ['PaymentRequest', 'Notification', 'DeviceMotionEvent', 'DeviceOrientationEvent', 'Accelerometer', 'Gyroscope', 'Magnetometer', 'AmbientLightSensor', 'IdleDetector', 'EyeDropper', 'BarcodeDetector', 'SpeechRecognition', 'webkitSpeechRecognition', 'RTCPeerConnection', 'WebTransport', 'WebSocket', 'SharedArrayBuffer'].filter(a => a in window)};
  r.storage = await safe(async () => {
    const v = 'v' + Date.now();
    document.cookie = 'inspect_' + D + '=' + v + '; path=/; max-age=3600; samesite=lax';
    localStorage.setItem('inspect', v); sessionStorage.setItem('inspect', v);
    const idb = await timeout(new Promise(ok => { const q = indexedDB.open('inspect', 1); q.onupgradeneeded = () => q.result.createObjectStore('kv');
      q.onerror = () => ok('error'); q.onsuccess = () => { const tx = q.result.transaction('kv', 'readwrite'); tx.objectStore('kv').put(v, 'k');
      tx.oncomplete = () => { const g = q.result.transaction('kv').objectStore('kv').get('k'); g.onsuccess = () => ok(g.result === v ? 'round trip ok' : 'mismatch'); }; }; }), 3000, 'no answer');
    let cache = 'unavailable'; if (window.caches) { const c = await caches.open('inspect'); await c.put('/inspect-cache', new Response(v)); cache = (await (await c.match('/inspect-cache')).text()) === v ? 'round trip ok' : 'mismatch'; }
    let sw = 'unavailable'; if (navigator.serviceWorker) { const reg = await timeout(navigator.serviceWorker.register('/sw.js'), 4000, null); sw = reg ? 'registered (scope ' + reg.scope + ')' : 'no answer'; }
    const est = navigator.storage && navigator.storage.estimate ? await navigator.storage.estimate() : null;
    return {cookieSet: document.cookie.includes('inspect_' + D + '=' + v), allCookieNames: document.cookie.split(';').map(s => s.trim().split('=')[0]).filter(Boolean),
      localStorage: localStorage.getItem('inspect') === v, sessionStorage: sessionStorage.getItem('inspect') === v, indexedDB: idb, cacheAPI: cache, serviceWorker: sw,
      quotaMB: est ? Math.round(est.quota / 1048576) : null, persisted: navigator.storage && navigator.storage.persisted ? await navigator.storage.persisted() : null,
      earlierVisitCookie: (document.cookie.match(/inspect_first=([^;]+)/) || [])[1] || null};
  });
  if (!document.cookie.includes('inspect_first=')) document.cookie = 'inspect_first=' + Date.now() + '; path=/; max-age=86400';
  r.permissions = await safe(async () => {
    const out = {}; if (!navigator.permissions) return {available: false};
    for (const n of ['geolocation', 'notifications', 'camera', 'microphone', 'accelerometer', 'gyroscope', 'magnetometer', 'clipboard-read', 'clipboard-write', 'persistent-storage', 'midi', 'background-sync']) {
      try { out[n] = (await navigator.permissions.query({name: n})).state; } catch (e) { out[n] = 'not supported'; }
    }
    return out;
  });
  r.media = await safe(async () => {
    const o = {};
    if (navigator.mediaCapabilities) for (const [n, t] of [['h264', 'video/mp4; codecs="avc1.42E01E"'], ['vp9', 'video/webm; codecs="vp09.00.10.08"'], ['av1', 'video/mp4; codecs="av01.0.05M.08"']]) {
      const i = await navigator.mediaCapabilities.decodingInfo({type: 'file', video: {contentType: t, width: 1920, height: 1080, bitrate: 2000000, framerate: 30}});
      o[n] = i.supported ? (i.powerEfficient ? 'supported, power-efficient' : 'supported') : 'not supported';
    }
    if (navigator.mediaDevices && navigator.mediaDevices.enumerateDevices) { const ds = await navigator.mediaDevices.enumerateDevices(); o.devices = ds.map(x => x.kind + (x.label ? ':' + x.label : ':(label hidden until permission)')); }
    return o;
  });
  r.network = await safe(async () => {
    const c = navigator.connection; const nav = performance.getEntriesByType('navigation')[0] || {};
    const o = {connection: c ? {effectiveType: c.effectiveType, rtt: c.rtt, downlink: c.downlink, saveData: c.saveData, type: c.type || null} : null,
      httpProtocol: nav.nextHopProtocol || null, ttfbMs: nav.responseStart ? Math.round(nav.responseStart - nav.requestStart) : null,
      loadMs: nav.loadEventEnd ? Math.round(nav.loadEventEnd) : null, transferBytes: nav.transferSize || null};
    o.webrtc = await safe(() => timeout(new Promise(ok => {
      const pc = new RTCPeerConnection({iceServers: []}); const cands = []; pc.createDataChannel('x');
      pc.onicecandidate = e => { if (e.candidate && e.candidate.candidate) { const p = e.candidate.candidate.split(' '); cands.push({type: p[7], protocol: p[2], address: p[4]}); } else { pc.close(); ok({candidates: cands, note: 'no STUN server is used, so only this device\'s own (host) candidates appear'}); } };
      pc.createOffer().then(x => pc.setLocalDescription(x));
    }), 4000, {candidates: [], note: 'no candidates within 4 s'}));
    return o;
  });
  r.battery = await safe(async () => navigator.getBattery ? (b => ({level: b.level, charging: b.charging}))(await navigator.getBattery()) : {available: false});
  r.sensors = await safe(() => timeout(new Promise(ok => {
    const o = {deviceMotion: null, deviceOrientation: null};
    window.addEventListener('devicemotion', e => { if (!o.deviceMotion) o.deviceMotion = {x: e.accelerationIncludingGravity && e.accelerationIncludingGravity.x, y: e.accelerationIncludingGravity && e.accelerationIncludingGravity.y, z: e.accelerationIncludingGravity && e.accelerationIncludingGravity.z, interval: e.interval}; }, {once: true});
    window.addEventListener('deviceorientation', e => { if (!o.deviceOrientation) o.deviceOrientation = {alpha: e.alpha, beta: e.beta, gamma: e.gamma}; }, {once: true});
    setTimeout(() => ok(o), 2500);
  }), 3000, {timeout: true}));
  r.geolocation = await safe(() => timeout(new Promise(ok => navigator.geolocation.getCurrentPosition(p => ok({lat: p.coords.latitude, lon: p.coords.longitude, accuracy: p.coords.accuracy}), e => ok({error: e.message, code: e.code}), {timeout: 4000})), 5000, {error: 'no answer within 5 s (a permission prompt may be open)'}));
  r.timing = {inspectMs: Math.round(performance.now() - T0), historyLength: history.length, referrer: document.referrer || null, visibility: document.visibilityState};
  return r;
}

// ---- interaction recorder ----
const G = {cur: null, n: 0, keys: [], scroll: []};
function originOf(e) {
  if (!e.isTrusted) return 'simulated';
  return navigator.webdriver ? 'automation' : 'browser input, origin not proven';
}
function startGesture(e) {
  G.n++; G.cur = {n: G.n, type: e.pointerType || 'touch', isTrusted: e.isTrusted, origin: originOf(e), webdriver: navigator.webdriver === true,
    t0: e.timeStamp, points: [[Math.round(e.clientX), Math.round(e.clientY), 0, e.pressure || 0]]};
}
function moveGesture(e) { if (G.cur) G.cur.points.push([Math.round(e.clientX), Math.round(e.clientY), Math.round(e.timeStamp - G.cur.t0), e.pressure || 0]); }
function endGesture(e) {
  if (!G.cur) return; const g = G.cur; G.cur = null; moveGesture(e);
  const p = g.points, a = p[0], b = p[p.length - 1]; let len = 0;
  for (let i = 1; i < p.length; i++) len += Math.hypot(p[i][0] - p[i-1][0], p[i][1] - p[i-1][1]);
  const dx = b[0] - a[0], dy = b[1] - a[1], straight = Math.hypot(dx, dy); g.durationMs = Math.round(e.timeStamp - g.t0);
  g.kind = straight < 20 ? (g.durationMs < 400 ? 'tap' : 'long press') : (Math.abs(dx) > Math.abs(dy) ? (dx > 0 ? 'swipe right' : 'swipe left') : (dy > 0 ? 'swipe down' : 'swipe up'));
  g.pathPx = Math.round(len); g.straightPx = Math.round(straight); g.speedPxPerS = g.durationMs ? Math.round(len * 1000 / g.durationMs) : null; g.pointCount = p.length;
  delete g.t0; draw(g); post('interaction', {gesture: g});
  document.getElementById('gcount').textContent = String(G.n);
}
function draw(g) {
  const c = document.getElementById('trail'); const x = c.getContext('2d'); const r = c.getBoundingClientRect();
  x.strokeStyle = g.origin === 'simulated' ? '#d9534f' : (g.origin === 'automation' ? '#f0ad4e' : '#337ab7'); x.lineWidth = 3; x.beginPath();
  g.points.forEach((q, i) => { const px = q[0] - r.left, py = q[1] - r.top; i ? x.lineTo(px, py) : x.moveTo(px, py); }); x.stroke();
}
function simulate() {
  const pad = document.getElementById('pad'); const r = pad.getBoundingClientRect(); const y = r.top + r.height / 2;
  const ev = (type, x) => pad.dispatchEvent(new PointerEvent(type, {bubbles: true, clientX: x, clientY: y, pointerType: 'touch', pressure: 0.5}));
  ev('pointerdown', r.left + 20); for (let k = 1; k <= 8; k++) ev('pointermove', r.left + 20 + k * 20); ev('pointerup', r.left + 180);
}
window.addEventListener('load', async () => {
  const pad = document.getElementById('pad');
  pad.addEventListener('pointerdown', startGesture); pad.addEventListener('pointermove', moveGesture);
  pad.addEventListener('pointerup', endGesture); pad.addEventListener('pointercancel', endGesture);
  const c = document.getElementById('trail'); c.width = pad.clientWidth; c.height = pad.clientHeight;
  document.getElementById('typing').addEventListener('keydown', e => { G.keys.push({t: Math.round(e.timeStamp), trusted: e.isTrusted, key: e.key.length === 1 ? 'char' : e.key}); });
  document.getElementById('typing').addEventListener('change', () => {
    const k = G.keys; const gaps = k.slice(1).map((x, i) => x.t - k[i].t);
    post('typing', {keys: k.length, trusted: k.filter(x => x.trusted).length, gapsMs: gaps, meanGapMs: gaps.length ? Math.round(gaps.reduce((a, b) => a + b, 0) / gaps.length) : null, webdriver: navigator.webdriver === true});
  });
  let lastY = scrollY, lastT = performance.now();
  addEventListener('scroll', () => { const now = performance.now(); G.scroll.push({dy: scrollY - lastY, ms: Math.round(now - lastT)}); lastY = scrollY; lastT = now; }, {passive: true});
  setInterval(() => { if (G.scroll.length) { const s = G.scroll.splice(0); const dist = s.reduce((a, b) => a + b.dy, 0); const ms = s.reduce((a, b) => a + b.ms, 0); post('scroll', {events: s.length, distancePx: dist, direction: dist > 0 ? 'down' : 'up', speedPxPerS: ms ? Math.round(Math.abs(dist) * 1000 / ms) : null}); } }, 1500);
  document.addEventListener('visibilitychange', () => post('lifecycle', {event: 'visibility ' + document.visibilityState}));
  addEventListener('focus', () => post('lifecycle', {event: 'focus'})); addEventListener('blur', () => post('lifecycle', {event: 'blur'}));
  addEventListener('pagehide', () => post('lifecycle', {event: 'pagehide'})); addEventListener('pageshow', e => post('lifecycle', {event: 'pageshow', persisted: e.persisted}));
  document.getElementById('simulate').addEventListener('click', simulate);
  const r = await inspect();
  await post('inspect', {inspect: r});
  window.__inspect = r;
  document.getElementById('status').textContent = 'collected';
  document.getElementById('summary').textContent = r.browser.engine + ' engine, ' + r.browser.os + ', ' + r.screen.width + 'x' + r.screen.height + ' CSS px at ' + r.screen.devicePixelRatio + 'x, ' + r.time.timeZone;
});
</script>
"""

INSPECT_BODY = """<h1>DeviceLab inspect: device <span id=dev></span></h1>
<p>This is a DeviceLab test page. It reads what any website can read and sends it only to this test server.</p>
<p>Status: <b id=status>collecting</b></p><p id=summary></p>
<div id=pad style="position:relative;height:300px;border:2px dashed #888;border-radius:12px;touch-action:none;user-select:none">
<canvas id=trail style="position:absolute;inset:0;width:100%;height:100%"></canvas>
<span style="position:absolute;left:8px;top:6px;color:#666">Touch or swipe here. Gestures: <b id=gcount>0</b>.
Blue = browser input (origin not proven), orange = automation, red = simulated by a script.</span></div>
<button id=simulate type=button>Simulate a swipe with a script</button>
<label>Typing test <input id=typing autocomplete=off></label>
<div style="height:1600px;background:linear-gradient(#fff,#dde)">scroll area</div><p id=end>end</p>
<script>document.getElementById('dev').textContent = new URLSearchParams(location.search).get('d') || '?';</script>
"""

SW_JS = "self.addEventListener('install', e => self.skipWaiting()); self.addEventListener('fetch', () => {});"
