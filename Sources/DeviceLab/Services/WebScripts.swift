import Foundation

/// JavaScript injected into device environments. Everything here runs inside
/// the page and is disclosed in the app's Privacy screen.
enum WebScripts {
    static let messageHandlerName = "deviceLab"

    private static func jsString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        let json = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(json.dropFirst().dropLast())
    }

    /// Emulation shim: screen size and pixel ratio as JavaScript sees them,
    /// plus the *simulated* location (geolocation, language, time zone).
    /// The device profile for page scripts. It changes nothing unless the page's own site is inside the
    /// identity scope: an authorized domain or a controlled test address (see IdentityScope). Elsewhere, and
    /// when the device's identity simulation is switched off, it only leaves a marker saying so.
    static func emulationShim(config: EnvironmentConfig, authorizedHosts: [String] = []) -> String {
        let hostList = "[" + authorizedHosts.map { jsString($0.lowercased()) }.joined(separator: ",") + "]"
        let landscape = config.orientation == .landscape
        let vp = config.viewportSize
        let loc = config.location
        let baseLang = loc.language.split(separator: "-").first.map(String.init) ?? loc.language
        let locationPart = config.locationEnabled ? """
          const lat = \(loc.latitude), lon = \(loc.longitude), acc = \(loc.accuracyMeters);
          const tz = \(jsString(loc.timeZoneID));
          const lang = \(jsString(loc.language));
          const langs = [lang, \(jsString(baseLang))];
          const position = () => ({ coords: { latitude: lat, longitude: lon, accuracy: acc, altitude: null,
              altitudeAccuracy: null, heading: null, speed: null }, timestamp: Date.now() });
          let watchSeq = 1;
          const geo = {
            getCurrentPosition(ok) { setTimeout(() => ok && ok(position()), 20); },
            watchPosition(ok) { const id = watchSeq++; setTimeout(() => ok && ok(position()), 20); return id; },
            clearWatch() {}
          };
          def(Navigator.prototype, 'geolocation', () => geo);
          def(Navigator.prototype, 'language', () => lang);
          def(Navigator.prototype, 'languages', () => langs);
          const RealDTF = Intl.DateTimeFormat;
          const PatchedDTF = function (locales, options) {
            const o = Object.assign({}, options || {});
            if (!o.timeZone) o.timeZone = tz;
            return new RealDTF(locales === undefined ? lang : locales, o);
          };
          PatchedDTF.prototype = RealDTF.prototype;
          PatchedDTF.supportedLocalesOf = RealDTF.supportedLocalesOf;
          Intl.DateTimeFormat = PatchedDTF;
          // TZ-BEGIN  Time zone: everything a page can ask a Date about local time follows the simulated zone
          // (reading, building from parts or text, changing parts, printing), the way a browser in that zone behaves.
          const RealDate = Date, DP = RealDate.prototype;
          let realZone = '';
          try { realZone = new RealDTF().resolvedOptions().timeZone; } catch (e) {}
          if (realZone !== tz) {
            const partsFmt = new RealDTF('en-US', { timeZone: tz, hourCycle: 'h23', era: 'short', year: 'numeric', month: 'numeric',
                day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric' });
            const nameFmt = new RealDTF('en-US', { timeZone: tz, timeZoneName: 'long' });
            const LIMIT = 8.64e15, DAY = 86400000;
            const realGetTime = DP.getTime, realSetTime = DP.setTime, realParse = RealDate.parse, realUTC = RealDate.UTC;
            const realOffsetMinutes = DP.getTimezoneOffset, setUTCYear = DP.setUTCFullYear, setUTCHour = DP.setUTCHours;
            const SPAN = 345600000, STEP = 900000;
            const spanCache = new Map(), stepCache = new Map();
            const measure = (t) => {
              if (t > LIMIT) t = LIMIT; else if (t < -LIMIT) t = -LIMIT;
              const p = {};
              partsFmt.formatToParts(new RealDate(t)).forEach(function (x) { p[x.type] = x.value; });
              let year = +p.year;
              if (p.era && p.era.charAt(0).toUpperCase() === 'B') year = 1 - year;
              const wall = new RealDate(0);
              setUTCYear.call(wall, year, +p.month - 1, +p.day);
              setUTCHour.call(wall, +p.hour % 24, +p.minute, +p.second, 0);
              const v = realGetTime.call(wall) - Math.floor(t / 1000) * 1000;
              return v !== v ? 0 : v;
            };
            // How far the simulated zone's clock is ahead of UTC at the instant t, in milliseconds.
            // Asking the system is slow, so answers are remembered: one per four days when the offset is
            // the same at both ends (no clock change in between), otherwise one per quarter of an hour.
            const off = (t) => {
              if (t > LIMIT) t = LIMIT; else if (t < -LIMIT) t = -LIMIT;
              const k = Math.floor(t / SPAN);
              let v = spanCache.get(k);
              if (v === undefined) {
                const a = measure(k * SPAN), b = measure((k + 1) * SPAN);
                v = a === b ? a : null;
                if (spanCache.size > 4000) spanCache.clear();
                spanCache.set(k, v);
              }
              if (v !== null) return v;
              const f = Math.floor(t / STEP);
              let w = stepCache.get(f);
              if (w === undefined) {
                w = measure(f * STEP);
                if (stepCache.size > 4000) stepCache.clear();
                stepCache.set(f, w);
              }
              return w;
            };
            // The instant at which the simulated zone's clock shows w (a clock reading written as if it were UTC).
            // A reading that is skipped or happens twice at a clock change is resolved the way browsers do it:
            // with the offset from before the change.
            const toUTC = (w) => {
              if (!(w >= -LIMIT - DAY && w <= LIMIT + DAY)) return NaN;
              const before = off(w - DAY), after = off(w + DAY);
              const a = w - before;
              if (before === after || off(a) === before) return a;
              const b = w - after;
              return off(b) === after ? b : a;
            };
            // The simulated zone's clock reading for a date, as a Date whose UTC fields hold that reading.
            const local = (d) => { const t = realGetTime.call(d); return new RealDate(t !== t ? NaN : t + off(t)); };
            const put = (name, fn) => {
              try { Object.defineProperty(fn, 'name', { value: name, configurable: true }); } catch (e) {}
              DP[name] = fn;
            };
            [['getFullYear','getUTCFullYear'],['getMonth','getUTCMonth'],['getDate','getUTCDate'],['getDay','getUTCDay'],
             ['getHours','getUTCHours'],['getMinutes','getUTCMinutes'],['getSeconds','getUTCSeconds'],
             ['getMilliseconds','getUTCMilliseconds']].forEach(function (p) {
              const utc = DP[p[1]];
              put(p[0], function () { return utc.call(local(this)); });
            });
            const getFullYear = DP.getFullYear;
            if (DP.getYear) put('getYear', function () { return getFullYear.call(this) - 1900; });
            put('getTimezoneOffset', function () { const t = realGetTime.call(this); return t !== t ? NaN : -off(t) / 60000; });
            // Changing a part works on the simulated clock reading, with JavaScript's own overflow rules.
            [['setFullYear','setUTCFullYear'],['setMonth','setUTCMonth'],['setDate','setUTCDate'],['setHours','setUTCHours'],
             ['setMinutes','setUTCMinutes'],['setSeconds','setUTCSeconds'],['setMilliseconds','setUTCMilliseconds']].forEach(function (p) {
              const utc = DP[p[1]], isYear = p[0] === 'setFullYear';
              put(p[0], function () {
                const t = realGetTime.call(this);
                const wall = new RealDate(t !== t ? (isYear ? 0 : NaN) : t + off(t));
                return realSetTime.call(this, toUTC(utc.apply(wall, arguments)));
              });
            });
            if (DP.setYear) put('setYear', function (y) {
              const t = realGetTime.call(this);
              const wall = new RealDate(t !== t ? 0 : t + off(t));
              y = Number(y);
              if (y !== y) return realSetTime.call(this, NaN);
              const whole = Math.trunc(y);
              return realSetTime.call(this, toUTC(setUTCYear.call(wall, whole >= 0 && whole <= 99 ? whole + 1900 : y)));
            });
            // Text to date. Date and time without a zone is a clock time in the simulated zone; a date alone is UTC;
            // text that names its own zone or offset is left to the engine.
            const isoLocal = /^([+-][0-9]{6}|[0-9]{4})-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}(:[0-9]{2}([.,][0-9]+)?)?$/;
            const isoDateOnly = /^([+-][0-9]{6}|[0-9]{4})(-[0-9]{2}(-[0-9]{2})?)?$/;
            const namedZone = /(^|[^a-z])(gmt|utc|ut|z|est|edt|cst|cdt|mst|mdt|pst|pdt)([^a-z]|$)/i;
            const numericZone = /[0-9]:[0-9]{2}(:[0-9]{2}([.,][0-9]+)?)? ?[+-][0-9]{2}(:?[0-9]{2})?/;
            const parseText = (text) => {
              const s = String(text);
              if (isoLocal.test(s)) {
                const w = realParse(s.replace(' ', 'T').replace(',', '.') + 'Z');
                if (w === w) return toUTC(w);
              }
              const real = realParse(text);
              if (real !== real || isoDateOnly.test(s) || namedZone.test(s) || numericZone.test(s)) return real;
              // An older format without a zone: the engine read it as a clock time in the iPhone's own zone.
              // Keep the clock time and place it in the simulated zone. Reading the same text once more as
              // GMT gives the clock time directly, also for a time the iPhone's own zone skips at a clock change.
              let w = real - realOffsetMinutes.call(new RealDate(real)) * 60000;
              const direct = realParse(s + ' GMT');
              if (direct === direct && Math.abs(direct - w) <= 7200000) w = direct;
              return toUTC(w);
            };
            const primitive = (v) => {
              if (v === null || (typeof v !== 'object' && typeof v !== 'function')) return v;
              const exotic = v[Symbol.toPrimitive];
              if (exotic !== undefined && exotic !== null) return exotic.call(v, 'default');
              const r = v.valueOf();
              if (r === null || (typeof r !== 'object' && typeof r !== 'function')) return r;
              return v.toString();
            };
            const build = (args) => {
              if (args.length === 0) return new RealDate();
              if (args.length === 1) {
                let v = args[0];
                if (v instanceof RealDate) { try { return new RealDate(realGetTime.call(v)); } catch (e) {} }
                v = primitive(v);
                return new RealDate(typeof v === 'string' ? parseText(v) : v);
              }
              return new RealDate(toUTC(realUTC.apply(null, args)));
            };
            // The page's Date makes real Date objects and shares the real prototype, so instanceof,
            // subclasses, JSON and copies keep working.
            const NewDate = function Date() {
              'use strict';
              if (!new.target) return DP.toString.call(new RealDate());
              const d = build(arguments);
              if (new.target !== NewDate) Object.setPrototypeOf(d, new.target.prototype);
              return d;
            };
            Object.defineProperty(NewDate, 'prototype', { value: DP, writable: false });
            Object.defineProperty(NewDate, 'length', { value: 7, configurable: true });
            const fixed = (name, value) => { Object.defineProperty(NewDate, name, { value: value, writable: true, enumerable: false, configurable: true }); };
            fixed('now', RealDate.now);
            fixed('UTC', realUTC);
            fixed('parse', function parse(text) { return parseText(text); });
            DP.constructor = NewDate;
            window.Date = NewDate;
            const pad = (n) => String(n).padStart(2, '0');
            const days = ['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
            const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
            const longName = (t) => { const p = nameFmt.formatToParts(new RealDate(t)).find(function (x) { return x.type === 'timeZoneName'; }); return p ? p.value : tz; };
            // Very old dates have no zone name of their own; browsers print the zone's present standard or summer name.
            const probes = [1736942400000, 1752580800000];
            const tzName = (t) => {
              try {
                let name = longName(t);
                if (name.indexOf('GMT') === 0) {
                  const y = new RealDate(t).getUTCFullYear();
                  const summer = off(t) > Math.min(off(realUTC(y, 0, 15)), off(realUTC(y, 6, 15)));
                  const a = off(probes[0]), b = off(probes[1]);
                  if (a !== b) name = longName(summer === (a > b) ? probes[0] : probes[1]);
                  else if (!summer) name = longName(probes[0]);
                }
                return name;
              } catch (e) { return tz; }
            };
            const gmt = (t) => { const o = Math.trunc(off(t) / 60000), a = Math.abs(o); return 'GMT' + (o >= 0 ? '+' : '-') + pad(Math.floor(a / 60)) + pad(a % 60); };
            const yearText = (y) => y >= 0 ? String(y).padStart(4, '0') : '-' + String(-y).padStart(6, '0');
            const dateText = (l) => days[l.getUTCDay()] + ' ' + months[l.getUTCMonth()] + ' ' + pad(l.getUTCDate()) + ' ' + yearText(l.getUTCFullYear());
            const timeText = (t, l) => pad(l.getUTCHours()) + ':' + pad(l.getUTCMinutes()) + ':' + pad(l.getUTCSeconds()) + ' ' + gmt(t) + ' (' + tzName(t) + ')';
            put('toDateString', function () { const t = realGetTime.call(this); return t !== t ? 'Invalid Date' : dateText(local(this)); });
            put('toTimeString', function () { const t = realGetTime.call(this); return t !== t ? 'Invalid Date' : timeText(t, local(this)); });
            put('toString', function () { const t = realGetTime.call(this); if (t !== t) return 'Invalid Date'; const l = local(this); return dateText(l) + ' ' + timeText(t, l); });
          }
          // TZ-END
          const realToLocale = DP.toLocaleString, realToLocaleDate = DP.toLocaleDateString, realToLocaleTime = DP.toLocaleTimeString;
          const withTz = (o) => Object.assign({ timeZone: tz }, o || {});
          DP.toLocaleString = function (l, o) { return realToLocale.call(this, l === undefined ? lang : l, withTz(o)); };
          DP.toLocaleDateString = function (l, o) { return realToLocaleDate.call(this, l === undefined ? lang : l, withTz(o)); };
          DP.toLocaleTimeString = function (l, o) { return realToLocaleTime.call(this, l === undefined ? lang : l, withTz(o)); };
          // Requests made by page scripts carry the simulated language (page loads get it from the app).
          const acceptLang = \(jsString(config.acceptLanguage ?? loc.language));
          if (window.fetch) {
            const realFetch = window.fetch;
            window.fetch = function (input, init) {
              try {
                const base = (init && init.headers) || (typeof Request !== 'undefined' && input instanceof Request ? input.headers : undefined);
                const h = new Headers(base || {});
                if (!h.has('accept-language')) { h.set('Accept-Language', acceptLang); init = Object.assign({}, init || {}, { headers: h }); }
              } catch (e) {}
              return realFetch.call(this, input, init);
            };
          }
          if (window.XMLHttpRequest) {
            const XP = XMLHttpRequest.prototype, realSet = XP.setRequestHeader, realSend = XP.send;
            XP.setRequestHeader = function (n, v) { if (String(n).toLowerCase() === 'accept-language') this.__dlLang = true; return realSet.call(this, n, v); };
            XP.send = function () { try { if (!this.__dlLang) realSet.call(this, 'Accept-Language', acceptLang); } catch (e) {} return realSend.apply(this, arguments); };
          }
        """ : ""
        return """
        (function () {
          try {
            // Device identity simulation is only for sites on the authorized list and for controlled test addresses.
            const inScope = \(IdentityScope.scriptRule);
            let pageHost = location.hostname;
            let localDocument = false;
            if (!pageHost) {
              // A document without a host (about:blank, a page built by the app): it belongs to the page that holds it.
              try { pageHost = window.top.location.hostname; localDocument = !pageHost; } catch (e) { pageHost = ''; }
            }
            if (!\(config.identitySimulationOn) || !(localDocument || inScope(pageHost, \(hostList)))) {
              window.__deviceLab = Object.freeze({ emulated: false, identitySimulation: false, device: \(jsString(config.spec.manufacturer + " " + config.spec.model)),
                reason: \(config.identitySimulationOn) ? 'this site is not on the authorized list' : 'switched off for this device',
                note: 'DeviceLab test environment. No device profile is simulated for this page: it sees the real WebKit of the iPhone it runs on.' });
              return;
            }
            const def = (obj, key, getter) => { try { Object.defineProperty(obj, key, { get: getter, configurable: true }); } catch (e) {} };
            def(window, 'devicePixelRatio', () => \(config.spec.devicePixelRatio));
            if (window.ScreenOrientation && screen.orientation) {
              def(ScreenOrientation.prototype, 'type', () => \(jsString(landscape ? "landscape-primary" : "portrait-primary")));
              def(ScreenOrientation.prototype, 'angle', () => \(landscape ? 90 : 0));
            }
            def(Screen.prototype, 'width', () => \(Int(vp.width)));
            def(Screen.prototype, 'height', () => \(Int(vp.height)));
            def(Screen.prototype, 'availWidth', () => \(Int(vp.width)));
            def(Screen.prototype, 'availHeight', () => \(Int(vp.height)));
            // matchMedia() resolution / device-pixel-ratio queries answer for the emulated pixel ratio.
            // (Stylesheets still use the iPhone's real density; WebKit gives apps no way to change that.)
            if (window.matchMedia) {
              const dpr = \(config.spec.devicePixelRatio), realMM = window.matchMedia;
              const YES = '(min-width: 0px)', NO = '(max-width: 0.0001px)';
              const re = /\\(\\s*(-webkit-)?(min-|max-)?(resolution|device-pixel-ratio)\\s*:\\s*([0-9.]+)\\s*(dppx|dpi|dpcm|x)?\\s*\\)/gi;
              window.matchMedia = function (query) {
                try {
                  const q = String(query).replace(re, function (m, wk, mm, feature, value, unit) {
                    let v = parseFloat(value);
                    if (feature.toLowerCase() === 'resolution') {
                      const u = (unit || 'dppx').toLowerCase();
                      v = u === 'dpi' ? v / 96 : u === 'dpcm' ? v * 2.54 / 96 : v;
                    }
                    const m2 = (mm || '').toLowerCase();
                    const ok = m2 === 'min-' ? dpr >= v - 1e-6 : m2 === 'max-' ? dpr <= v + 1e-6 : Math.abs(dpr - v) < 1e-6;
                    return ok ? YES : NO;
                  });
                  return realMM.call(window, q);
                } catch (e) { return realMM.call(window, query); }
              };
            }
            // Keep navigator.platform/vendor consistent with the profile's user agent.
            def(Navigator.prototype, 'platform', () => \(jsString(config.spec.platform == .iOS ? "iPhone" : "Linux armv81")));
            def(Navigator.prototype, 'vendor', () => \(jsString(config.spec.platform == .iOS ? "Apple Computer, Inc." : "Google Inc.")));
            \(locationPart)
            \(config.sendsGPC ? "def(Navigator.prototype, 'globalPrivacyControl', () => true);" : "")
            window.__deviceLab = Object.freeze({ emulated: true, identitySimulation: true, engine: 'Apple WebKit (not Android Chrome)', device: \(jsString(config.spec.manufacturer + " " + config.spec.model)),
              simulatedLocation: \(config.locationEnabled), note: 'DeviceLab emulated test environment, not a physical device' });
          } catch (e) {}
        })();
        """
    }

    /// Owner-approved test mode: on the verified sites listed, requests the page's own scripts make to its
    /// own site (fetch and XMLHttpRequest) carry the test header too, so the owner can see them in their logs.
    /// Requests to other sites get nothing extra (they are blocked in this mode anyway).
    static func ownerModeScript(domains: [String], header: String, value: String) -> String {
        let list = "[" + domains.map(jsString).joined(separator: ",") + "]"
        return """
        (function () {
          try {
            const domains = \(list), host = location.hostname.toLowerCase();
            if (!domains.some(function (d) { return host === d || host.endsWith('.' + d); })) return;
            const name = \(jsString(header)), value = \(jsString(value));
            const same = function (u) { try { return new URL(u, location.href).origin === location.origin; } catch (e) { return false; } };
            if (window.fetch) {
              const realFetch = window.fetch;
              window.fetch = function (input, init) {
                try {
                  const u = (typeof Request !== 'undefined' && input instanceof Request) ? input.url : String(input);
                  if (same(u)) {
                    const base = (init && init.headers) || (typeof Request !== 'undefined' && input instanceof Request ? input.headers : undefined);
                    const h = new Headers(base || {});
                    h.set(name, value);
                    init = Object.assign({}, init || {}, { headers: h });
                  }
                } catch (e) {}
                return realFetch.call(this, input, init);
              };
            }
            if (window.XMLHttpRequest) {
              const XP = XMLHttpRequest.prototype, realOpen = XP.open, realSend = XP.send, realSet = XP.setRequestHeader;
              XP.open = function (m, u) { this.__dlSame = same(u); return realOpen.apply(this, arguments); };
              XP.send = function () { try { if (this.__dlSame) realSet.call(this, name, value); } catch (e) {} return realSend.apply(this, arguments); };
            }
          } catch (e) {}
        })();
        """
    }

    /// Reports JavaScript errors, unhandled promise rejections, console.error
    /// calls and failed sub-resources back to the app.
    static let errorCapture = """
    (function () {
      const post = (kind, msg) => { try { window.webkit.messageHandlers.\(messageHandlerName).postMessage({ kind: kind, message: String(msg).slice(0, 500) }); } catch (e) {} };
      window.addEventListener('error', function (e) {
        const t = e.target;
        if (t && t !== window && (t.src || t.href)) { post('resource', 'Failed to load ' + (t.src || t.href)); return; }
        post('error', (e.message || 'Error') + (e.filename ? ' @ ' + e.filename + ':' + e.lineno : ''));
      }, true);
      window.addEventListener('unhandledrejection', function (e) {
        const r = e.reason; post('rejection', 'Unhandled rejection: ' + (r && (r.message || r.stack) || r));
      });
      const ce = console.error;
      console.error = function () { post('console', Array.prototype.map.call(arguments, String).join(' ')); return ce.apply(console, arguments); };
    })();
    """

    /// Body for `callAsyncJavaScript`; returns a JSON string with page metrics.
    static let collectMetrics = """
    const nav = performance.getEntriesByType('navigation')[0] || null;
    const res = performance.getEntriesByType('resource');
    const de = document.documentElement, body = document.body;
    const vw = window.innerWidth;
    const docW = Math.max(de.scrollWidth, body ? body.scrollWidth : 0);
    const docH = Math.max(de.scrollHeight, body ? body.scrollHeight : 0);
    let small = 0;
    document.querySelectorAll('a[href],button,input:not([type=hidden]),select,textarea,[role=button]').forEach(function (el) {
      const r = el.getBoundingClientRect();
      if (r.width > 0 && r.height > 0 && (r.width < 24 || r.height < 24)) small++;
    });
    let smallText = 0, seen = 0;
    const textEls = document.querySelectorAll('p,li,span,a,td,label,small,div');
    for (const el of textEls) {
      if (seen++ > 3000) break;
      if (el.childElementCount === 0 && el.textContent && el.textContent.trim().length > 1) {
        const fs = parseFloat(getComputedStyle(el).fontSize);
        if (fs && fs < 12) smallText++;
      }
    }
    let unlabeled = 0;
    document.querySelectorAll('input,select,textarea').forEach(function (el) {
      const type = (el.getAttribute('type') || '').toLowerCase();
      if (['hidden','submit','button','reset','image'].includes(type)) return;
      const hasLabel = (el.id && document.querySelector('label[for="' + CSS.escape(el.id) + '"]')) || el.closest('label')
        || el.getAttribute('aria-label') || el.getAttribute('aria-labelledby') || el.getAttribute('title');
      if (!hasLabel) unlabeled++;
    });
    const links = [];
    document.querySelectorAll('a[href]').forEach(function (a) {
      try {
        const u = new URL(a.href, location.href);
        if (u.origin === location.origin && (u.protocol === 'http:' || u.protocol === 'https:')) {
          u.hash = '';
          if (!links.includes(u.href) && u.href !== location.href) links.push(u.href);
        }
      } catch (e) {}
    });
    let transfer = nav ? (nav.transferSize || 0) : 0;
    let failed = 0;
    res.forEach(function (r) { transfer += (r.transferSize || 0); if (r.responseStatus && r.responseStatus >= 400) failed++; });
    const slow = res.slice().sort(function (a, b) { return b.duration - a.duration; }).slice(0, 8).map(function (r) {
      return { url: r.name, type: r.initiatorType, durationMs: Math.round(r.duration), transferBytes: r.transferSize || 0 };
    });
    return JSON.stringify({
      title: document.title,
      href: location.href,
      ttfb: nav ? Math.round(nav.responseStart - nav.startTime) : null,
      dcl: nav ? Math.round(nav.domContentLoadedEventEnd - nav.startTime) : null,
      load: nav && nav.loadEventEnd > 0 ? Math.round(nav.loadEventEnd - nav.startTime) : null,
      transferKB: Math.round(transfer / 102.4) / 10,
      resourceCount: res.length,
      viewportWidth: vw, docWidth: docW, docHeight: docH,
      viewportMeta: !!document.querySelector('meta[name="viewport"]'),
      smallTapTargets: small, smallText: smallText,
      forms: document.forms.length, unlabeledInputs: unlabeled,
      links: links.slice(0, 30), failedResources: failed, slowest: slow
    });
    """

    /// Body for `callAsyncJavaScript`; lists resources for the network inspector.
    static let networkEntries = """
    const out = performance.getEntriesByType('resource').map(function (r) {
      return { url: r.name, type: r.initiatorType, durationMs: Math.round(r.duration), transferBytes: r.transferSize || 0 };
    });
    const nav = performance.getEntriesByType('navigation')[0];
    if (nav) out.unshift({ url: nav.name, type: 'document', durationMs: Math.round(nav.duration), transferBytes: nav.transferSize || 0 });
    return JSON.stringify(out);
    """

    static func scroll(_ direction: String) -> String {
        switch direction {
        case "top": return "window.scrollTo({top: 0, behavior: 'smooth'}); return 'ok';"
        case "up": return "window.scrollBy({top: -window.innerHeight * 0.8, behavior: 'smooth'}); return 'ok';"
        case "bottom": return "window.scrollTo({top: document.documentElement.scrollHeight, behavior: 'smooth'}); return 'ok';"
        default: return "window.scrollBy({top: window.innerHeight * 0.8, behavior: 'smooth'}); return 'ok';"
        }
    }
}
