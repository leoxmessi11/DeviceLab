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
    static func emulationShim(config: EnvironmentConfig) -> String {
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
          const partsFmt = new RealDTF('en-US', { timeZone: tz, hourCycle: 'h23', year: 'numeric', month: 'numeric',
              day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric' });
          Date.prototype.getTimezoneOffset = function () {
            const t = this.getTime();
            if (isNaN(t)) return NaN;
            const p = {}; partsFmt.formatToParts(this).forEach(x => { p[x.type] = x.value; });
            const asUTC = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour % 24, +p.minute, +p.second);
            return Math.round((Math.floor(t / 1000) * 1000 - asUTC) / 60000);
          };
          const RealDate = Date, DP = Date.prototype;
          // Local-time getters read the simulated time zone (UTC fields of a shifted copy).
          const shifted = (d) => new RealDate(d.getTime() - d.getTimezoneOffset() * 60000);
          [['getFullYear','getUTCFullYear'],['getMonth','getUTCMonth'],['getDate','getUTCDate'],['getDay','getUTCDay'],
           ['getHours','getUTCHours'],['getMinutes','getUTCMinutes'],['getSeconds','getUTCSeconds']].forEach(function (p) {
            const utc = DP[p[1]];
            DP[p[0]] = function () { return isNaN(this.getTime()) ? NaN : utc.call(shifted(this)); };
          });
          const pad = (n) => String(n).padStart(2, '0');
          const days = ['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
          const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
          const tzName = (d) => { try { const p = new RealDTF('en-US', { timeZone: tz, timeZoneName: 'long' }).formatToParts(d).find(x => x.type === 'timeZoneName'); return p ? p.value : tz; } catch (e) { return tz; } };
          const gmt = (d) => { const o = -d.getTimezoneOffset(); const s = o >= 0 ? '+' : '-'; const a = Math.abs(o); return 'GMT' + s + pad(Math.floor(a / 60)) + pad(a % 60); };
          DP.toDateString = function () { if (isNaN(this.getTime())) return 'Invalid Date'; return days[this.getDay()] + ' ' + months[this.getMonth()] + ' ' + pad(this.getDate()) + ' ' + this.getFullYear(); };
          DP.toTimeString = function () { if (isNaN(this.getTime())) return 'Invalid Date'; return pad(this.getHours()) + ':' + pad(this.getMinutes()) + ':' + pad(this.getSeconds()) + ' ' + gmt(this) + ' (' + tzName(this) + ')'; };
          DP.toString = function () { if (isNaN(this.getTime())) return 'Invalid Date'; return this.toDateString() + ' ' + this.toTimeString(); };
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
            const def = (obj, key, getter) => { try { Object.defineProperty(obj, key, { get: getter, configurable: true }); } catch (e) {} };
            def(window, 'devicePixelRatio', () => \(config.spec.devicePixelRatio));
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
            window.__deviceLab = Object.freeze({ emulated: true, device: \(jsString(config.spec.manufacturer + " " + config.spec.model)),
              simulatedLocation: \(config.locationEnabled), note: 'DeviceLab emulated test environment, not a physical device' });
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
