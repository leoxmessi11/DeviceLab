const { chromium } = require('playwright');
const fs = require('fs'), http = require('http');
const read = f => fs.readFileSync(__dirname + '/' + (f.endsWith('.js') ? 'build/' + f : f), 'utf8');
(async () => {
  const apiSeen = {};
  const server = http.createServer((req, res) => {
    if (req.url.startsWith('/api')) { apiSeen[req.url] = req.headers['accept-language'] || null; res.setHeader('content-type', 'text/plain'); return res.end('ok'); }
    res.setHeader('content-type','text/html'); res.end(read('test.html'));
  }).listen(0);
  const port = server.address().port;
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 384, height: 832 } });
  await page.addInitScript(`window.__msgs=[];window.webkit={messageHandlers:{deviceLab:{postMessage:m=>window.__msgs.push(m)}}};`);
  await page.addInitScript(read('shim.js'));
  await page.addInitScript(read('errors.js'));
  const pageErrors = [];
  page.on('pageerror', e => pageErrors.push(e.message));
  await page.goto(`http://127.0.0.1:${port}/`);
  await page.waitForTimeout(300);
  const fails = [];
  const check = (name, cond, got) => { console.log((cond ? 'PASS ' : 'FAIL ') + name + ' -> ' + JSON.stringify(got)); if (!cond) fails.push(name); };
  const env = await page.evaluate(async () => {
    const pos = await new Promise(r => navigator.geolocation.getCurrentPosition(r));
    return { dpr: devicePixelRatio, sw: screen.width, sh: screen.height, lang: navigator.language, langs: navigator.languages,
      lat: pos.coords.latitude, lon: pos.coords.longitude,
      tz: Intl.DateTimeFormat().resolvedOptions().timeZone,
      offset: new Date('2026-01-15T12:00:00Z').getTimezoneOffset(),
      locale: new Date('2026-01-15T12:00:00Z').toLocaleString(),
      flag: window.__deviceLab && window.__deviceLab.simulatedLocation,
      hours: new Date('2026-01-15T12:00:00Z').getHours(), day: new Date('2026-01-15T20:00:00Z').getDate(),
      str: new Date('2026-01-15T12:00:00Z').toString(), dateStr: new Date('2026-01-15T20:00:00Z').toDateString(),
      platform: navigator.platform, vendor: navigator.vendor };
  });
  check('devicePixelRatio', env.dpr === 3.75, env.dpr);
  check('screen size', env.sw === 384 && env.sh === 832, [env.sw, env.sh]);
  check('language', env.lang === 'ja-JP' && env.langs[1] === 'ja', env.langs);
  check('geolocation', env.lat === 35.6762 && env.lon === 139.6503, [env.lat, env.lon]);
  check('time zone', env.tz === 'Asia/Tokyo', env.tz);
  check('tz offset (Tokyo = -540)', env.offset === -540, env.offset);
  check('toLocaleString in Tokyo time', /21/.test(env.locale), env.locale);
  check('simulated flag', env.flag === true, env.flag);
  check('getHours in Tokyo (12:00Z -> 21)', env.hours === 21, env.hours);
  check('getDate rolls over in Tokyo (20:00Z -> 16th)', env.day === 16, env.day);
  check('Date toString uses Tokyo', /21:00:00 GMT\+0900 \(Japan Standard Time\)/.test(env.str), env.str);
  check('toDateString uses Tokyo date', env.dateStr === 'Fri Jan 16 2026', env.dateStr);
  check('navigator.platform matches Android profile', env.platform === 'Linux armv81', env.platform);
  check('navigator.vendor matches Chrome profile', env.vendor === 'Google Inc.', env.vendor);
  const mq = await page.evaluate(() => ({
    min3: matchMedia('(min-resolution: 3dppx)').matches, min4: matchMedia('(min-resolution: 4dppx)').matches,
    wk2: matchMedia('(-webkit-min-device-pixel-ratio: 2)').matches, max300dpi: matchMedia('(max-resolution: 300dpi)').matches,
    combo: matchMedia('(min-width: 100px) and (min-resolution: 3dppx)').matches, width: matchMedia('(max-width: 400px)').matches }));
  check('matchMedia resolution follows profile DPR 3.75', mq.min3 && !mq.min4 && mq.wk2 && !mq.max300dpi && mq.combo, mq);
  check('matchMedia non-resolution queries unchanged', mq.width === true, mq.width);
  await page.evaluate(async () => {
    await fetch('/api?fetch');
    await fetch('/api?explicit', { headers: { 'Accept-Language': 'fr-FR' } });
    await fetch(new Request('/api?request'));
    await new Promise(ok => { const x = new XMLHttpRequest(); x.open('GET', '/api?xhr'); x.onload = ok; x.onerror = ok; x.send(); });
  });
  check('fetch sends simulated Accept-Language', apiSeen['/api?fetch'] === 'ja-JP,ja;q=0.9', apiSeen);
  check('fetch(Request) sends simulated Accept-Language', apiSeen['/api?request'] === 'ja-JP,ja;q=0.9', apiSeen['/api?request']);
  check('XMLHttpRequest sends simulated Accept-Language', apiSeen['/api?xhr'] === 'ja-JP,ja;q=0.9', apiSeen['/api?xhr']);
  check('page-chosen Accept-Language is respected', apiSeen['/api?explicit'] === 'fr-FR', apiSeen['/api?explicit']);
  const msgs = await page.evaluate(() => window.__msgs);
  check('captures JS error', msgs.some(m => m.kind === 'error' && /nope/.test(m.message)), msgs);
  check('captures console.error', msgs.some(m => m.kind === 'console'), msgs.length);
  check('captures unhandled rejection', msgs.some(m => m.kind === 'rejection' && /boom/.test(m.message)), msgs.length);
  // Metrics body is run as an async function body, like WKWebView.callAsyncJavaScript.
  const json = await page.evaluate(body => (new Function('return (async () => {' + body + '})()'))(), read('metrics.js'));
  const m = JSON.parse(json);
  check('metrics title', m.title === 'DeviceLab fixture', m.title);
  check('horizontal overflow detected', m.docWidth > m.viewportWidth, [m.docWidth, m.viewportWidth]);
  check('no viewport meta', m.viewportMeta === false, m.viewportMeta);
  check('small tap target', m.smallTapTargets >= 1, m.smallTapTargets);
  check('small text', m.smallText >= 2, m.smallText);
  check('forms + unlabeled', m.forms === 1 && m.unlabeledInputs === 1, [m.forms, m.unlabeledInputs]);
  check('same-site links only, hash stripped', m.links.length === 2 && m.links.every(l => l.startsWith(`http://127.0.0.1:${port}/page`)) && !m.links.some(l => l.includes('#')), m.links);
  check('timing numbers', typeof m.ttfb === 'number' && typeof m.dcl === 'number', [m.ttfb, m.dcl, m.load]);
  const net = JSON.parse(await page.evaluate(body => (new Function('return (async () => {' + body + '})()'))(), read('network.js')));
  check('network entries include document', net.length >= 1 && net[0].type === 'document', net[0]);
  await browser.close(); server.close();
  console.log(fails.length ? `\n${fails.length} FAILED` : '\nALL JS CHECKS PASSED');
  process.exit(fails.length ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
