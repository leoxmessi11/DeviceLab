// Checks the time-zone part of DeviceLab's page script against a real JavaScript engine.
//
// The page script (Sources/DeviceLab/Services/WebScripts.swift, between the TZ-BEGIN marker and the
// "Requests made by page scripts" comment) makes a page see a simulated time zone although the phone is
// in another one. Here the same text is run in Node whose own zone is "the phone's zone", and every
// answer is compared with a second Node process that really runs in the simulated zone and has no script.
//
//   node Tests/JS/dates/run.mjs            (uses the Node that runs it; Node 20 or newer)
//
// Exit code 0 = every comparison is identical.
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const here = path.dirname(fileURLToPath(import.meta.url));
const swift = readFileSync(path.join(here, '../../../Sources/DeviceLab/Services/WebScripts.swift'), 'utf8');

function shimText() {
  const from = swift.indexOf('const RealDTF = Intl.DateTimeFormat;');
  const to = swift.indexOf('// Requests made by page scripts');
  if (from < 0 || to < 0 || !swift.slice(from, to).includes('// TZ-BEGIN')) throw new Error('markers not found in WebScripts.swift');
  const text = swift.slice(from, to);
  if (text.includes('\\')) throw new Error('the time-zone script must not contain backslashes (it lives inside a Swift string)');
  return text;
}

// ---------- the expressions that are compared ----------
function expressions() {
  const list = [];
  const add = (e) => list.push(e);
  // Building from parts.
  for (const args of ['2026,0,15', '2026,0,15,10,30,45,123', '2026,0', '2026,5,20,18,45,30', '99,0,1', '0,0,1', '-1,0,1', '100,0,1',
    '2026,12,32,25,61,61,1001', '2026,-1,0', 'NaN,0', "2026,0,15,'10'", '275760,8,12', '275760,8,14', '-271821,3,21', '1969,11,31,23,59,59',
    '1970,0,1', '1985,6,1,12', '2000,1,29', '2038,0,19,3,14,8', '2100,11,31,23,59,59,999', '1950,5,1', '2026,0,15,undefined', '2026,0,15,null',
    // clock changes: US, Europe, Australia, Chatham, Brazil (none now), around midnight too
    '2026,2,8,1,59,59', '2026,2,8,2,0', '2026,2,8,2,30', '2026,2,8,3,0', '2026,10,1,0,30', '2026,10,1,1,0', '2026,10,1,1,30', '2026,10,1,2,0',
    '2026,2,29,0,59', '2026,2,29,1,30', '2026,2,29,2,30', '2026,2,29,3,30', '2026,9,25,0,30', '2026,9,25,1,30', '2026,9,25,2,30', '2026,9,25,3,30',
    '2026,9,4,1,59', '2026,9,4,2,30', '2026,9,4,3,0', '2026,3,5,1,30', '2026,3,5,2,30', '2026,3,5,3,30',
    '2026,8,27,2,30', '2026,8,27,2,45', '2026,8,27,3,0', '2026,8,27,3,45', '2026,3,5,2,45', '2026,3,5,3,44',
    '2026,2,28,23,59,59', '2026,2,29', '2026,10,1', '2026,10,2', '2018,10,4,0,0', '2018,10,3,23,30', '2019,1,16,23,30', '2011,11,30,12']) {
    add(`new Date(${args}).getTime()`);
  }
  // Building from text and Date.parse.
  const texts = ['2026-01-15', '2026-01', '2026', '2026-01-15T10:00:00', '2026-01-15T10:00', '2026-01-15T10:00:00.123', '2026-01-15T10:00:00Z',
    '2026-01-15T10:00:00.000Z', '2026-01-15T10:00:00+05:30', '2026-01-15T10:00:00-08:00', '2026-01-15 10:00:00', '2026-01-15 10:00',
    '2026-03-08T02:30:00', '2026-03-08T03:00:00', '2026-11-01T01:30:00', '2026-03-29T02:30:00', '2026-10-25T02:30:00', '2026-10-04T02:30:00',
    '2026-04-05T02:30:00', '2026-06-15T12:00:00', '2026-12-31T23:59:59.999', '2026-01-15T24:00:00', '2026-13-45T10:00:00', '2026-01-15T25:00:00',
    'Jan 15, 2026 10:00:00', 'January 15, 2026', '2026/01/15 10:00', '2026/01/15', '1/15/2026', '1/15/2026 10:00 PM', '15 January 2026 10:00',
    'Thu, 15 Jan 2026 10:00:00 GMT', 'Thu Jan 15 2026 10:00:00 GMT+0100 (Central European Standard Time)', 'Jan 15 2026 10:00 UTC',
    'Jan 15 2026 10:00:00 GMT-0800', '15 Jan 2026 10:00 PST', 'Jan 15 2026 10:00:00 +0530', 'Mar 8 2026 02:30', 'Nov 1 2026 01:30',
    'Jun 15 2026 12:00', 'Dec 31 1969 23:59:59', 'garbage', '', ' 2026-01-15T10:00:00 ', '+002026-01-15T10:00:00', '1970-01-01T00:00:00'];
  for (const t of texts) { add(`new Date(${JSON.stringify(t)}).getTime()`); add(`Date.parse(${JSON.stringify(t)})`); }
  // Other single arguments.
  for (const a of ['new Date(2026,0,15,10)', '1768471200000', 'null', 'undefined', 'true', '"1768471200000"', '{valueOf(){return 5}}',
    "{toString(){return '2026-01-15T10:00:00'}, valueOf(){return {}}}", "{[Symbol.toPrimitive](){return 'Jun 15 2026 12:00'}}", '[2026,1,2]', 'NaN', '8.64e15', '8.64e15+1', '-8.64e15']) {
    add(`new Date(${a}).getTime()`);
  }
  // Reading parts and printing, for many instants.
  const instants = [];
  for (let t = Date.UTC(2026, 0, 1); t < Date.UTC(2027, 0, 1); t += 6 * 3600000 + 1234567) instants.push(t);
  for (const [m, d] of [[2, 8], [2, 29], [3, 5], [8, 27], [9, 4], [9, 25], [10, 1]]) {
    for (let t = Date.UTC(2026, m, d - 1, 6); t < Date.UTC(2026, m, d + 1, 6); t += 15 * 60000) instants.push(t, t - 1);
  }
  for (const y of [1971, 1975, 1985, 1996, 2000, 2010, 2018, 2019, 2024, 2038, 2050, 2100, 2500]) for (const m of [0, 3, 6, 9]) instants.push(Date.UTC(y, m, 14, 9, 30, 15, 250));
  instants.push(0, -1, 1, 86399999, -86400000);
  const read = 'd.getFullYear(), d.getMonth(), d.getDate(), d.getDay(), d.getHours(), d.getMinutes(), d.getSeconds(), d.getMilliseconds(), d.getTimezoneOffset(), d.getYear()';
  for (const t of instants) add(`(d => [${read}])(new Date(${t}))`);
  for (let i = 0; i < instants.length; i += 7) {
    // Before 1970 engines do not agree with themselves on the zone's NAME in brackets (V8 prints
    // "Daylight Time" for Sydney on 1 Jan 1970 although the clock was on standard time), so for those
    // few dates the name is left out of the comparison. The date, time and GMT offset are still compared.
    const tail = instants[i] < 0 ? ".replace(/ [(].*[)]$/, '')" : '';
    add(`new Date(${instants[i]}).toString()${tail}`); add(`new Date(${instants[i]}).toDateString()`); add(`new Date(${instants[i]}).toTimeString()${tail}`);
    add(`new Date(${instants[i]}).toLocaleString('en-US')`); add(`new Date(${instants[i]}).toLocaleDateString('en-GB')`); add(`new Date(${instants[i]}).toLocaleTimeString('de-DE')`);
    add(`String(new Date(${instants[i]}))${tail}`); add(`(new Date(${instants[i]}) + '')${tail}`);
  }
  // Round trip: parts read from a date build the same date again (except inside a repeated hour).
  for (let i = 0; i < instants.length; i += 3) add(`(d => new Date(d.getFullYear(), d.getMonth(), d.getDate(), d.getHours(), d.getMinutes(), d.getSeconds(), d.getMilliseconds()).getTime())(new Date(${instants[i]}))`);
  // Changing parts.
  const bases = ['2026,0,31,10,30,15,500', '2026,2,7,2,30', '2026,2,8,12', '2026,9,31,1,30', '2026,10,1,12', '2026,2,28,2,30', '2026,9,24,2,30',
    '2026,9,3,2,30', '2026,3,4,2,30', '2024,1,29,23,59,59,999', '2026,11,31,23,59,59,999', '1970,0,1'];
  const changes = ['setDate(32)', 'setDate(0)', 'setDate(-5)', 'setDate(d.getDate()+1)', 'setDate(NaN)', 'setMonth(1)', 'setMonth(13)', 'setMonth(-1)', 'setMonth(5, 31)',
    'setFullYear(2027)', 'setFullYear(2024, 1, 29)', 'setFullYear(99)', 'setFullYear(2026, 2, 8)', 'setHours(25)', 'setHours(2, 30)', 'setHours(0, 0, 0, 0)', 'setHours(-1)',
    'setHours(1, 30, 0, 0)', 'setHours()', 'setMinutes(90)', 'setMinutes(-1)', 'setMinutes(30, 30, 30)', 'setSeconds(3600)', 'setSeconds(-1, 5)', 'setMilliseconds(-1)',
    'setMilliseconds(86400000)', 'setYear(99)', 'setYear(2030)', 'setYear(NaN)', "setHours('7')", 'setDate(d.getDate()+1) && d.setDate(d.getDate()+1)'];
  for (const b of bases) for (const c of changes) add(`(d => [d.${c}, d.getTime()])(new Date(${b}))`);
  for (const t of [Date.UTC(2026, 10, 1, 8, 30), Date.UTC(2026, 10, 1, 9, 30), Date.UTC(2026, 9, 25, 0, 30), Date.UTC(2026, 9, 25, 1, 30), Date.UTC(2026, 3, 4, 15, 30), Date.UTC(2026, 3, 4, 16, 30)]) {
    for (const c of ['setMilliseconds(5)', 'setSeconds(1)', 'setMinutes(31)', 'setHours(d.getHours())', 'setDate(d.getDate())']) add(`(d => [d.${c}, d.getTime()])(new Date(${t}))`);
  }
  for (const c of ['setFullYear(2026)', 'setFullYear(2026, 5, 15)', 'setHours(5)', 'setDate(3)', 'setMonth(2)', 'setYear(2026)', 'setMilliseconds(1)']) add(`(d => [d.${c}, d.getTime()])(new Date(NaN))`);
  // Loops that pages really write.
  add('(() => { let n = 0; for (let d = new Date(2026,0,15); d <= new Date(2026,0,20) && n < 1000; d.setDate(d.getDate()+1)) n++; return n; })()');
  add('(() => { let n = 0; const out = []; for (let d = new Date(2026,2,1); d.getMonth() === 2 && n < 100; d.setDate(d.getDate()+1)) { n++; out.push(d.getDate()); } return out.join(); })()');
  add('(() => { const out = []; for (let d = new Date(2026,9,20); d < new Date(2026,10,5) && out.length < 100; d.setDate(d.getDate()+1)) out.push(d.getTime()); return out.join(); })()');
  add('(() => { const out = []; const d = new Date(2026,0,31); for (let i = 0; i < 14; i++) { d.setMonth(d.getMonth()+1); out.push(d.getTime()); } return out.join(); })()');
  add('(() => { const out = []; const d = new Date(2026,2,7,22); for (let i = 0; i < 12; i++) { d.setHours(d.getHours()+1); out.push(d.getTime()); } return out.join(); })()');
  add('(() => { const out = []; const d = new Date(2026,9,31,22); for (let i = 0; i < 12; i++) { d.setMinutes(d.getMinutes()+30); out.push(d.getTime()); } return out.join(); })()');
  add('(() => { const d = new Date(2026, 5, 20, 18, 45, 30); d.setHours(0,0,0,0); return [d.getFullYear(), d.getMonth(), d.getDate(), d.getHours(), d.getMinutes(), d.getSeconds(), d.getTime()]; })()');
  add('(() => { const a = new Date(2026,0,15), b = new Date(2026,6,15); return Math.round((b - a) / 86400000); })()');
  // Date stays a drop-in.
  for (const e of ['new Date() instanceof Date', 'Object.prototype.toString.call(new Date())', 'Date.prototype.constructor === Date', 'new Date().constructor === Date', 'Date.name', 'Date.length',
    'typeof Date()', 'typeof Date.now()', 'Math.abs(Date.now() - new Date().getTime()) < 2000', 'Date.UTC(2026,0,15,10)', 'Date.UTC(2026)', 'typeof Date.parse', 'Date.parse.length',
    "(() => { class X extends Date { year() { return this.getFullYear(); } } const x = new X(2026,5,1); return [x instanceof X, x instanceof Date, x.year(), x.getTime(), Object.prototype.toString.call(x)]; })()",
    'Reflect.construct(Date, [2026,0,15]).getTime()', 'JSON.stringify({ d: new Date(2026,0,15,10) })', 'structuredClone(new Date(2026,0,15)).getTime()', 'structuredClone(new Date(2026,0,15)) instanceof Date',
    '+new Date(2026,0,15)', 'new Date(2026,0,15) - new Date(2026,0,14)', '`${new Date(2026,0,15,10)}`', 'new Date(2026,0,15,10).toISOString()', 'new Date(2026,0,15,10).toJSON()', 'new Date(2026,0,15,10).toUTCString()',
    'new Date(2026,0,15,10).valueOf()', 'Object.getOwnPropertyNames(Date).sort().join()', "Object.keys(Date).join()", 'Date().slice(0, 15) === new Date().toString().slice(0, 15)', 'new Date(NaN).toString()', 'new Date(NaN).toDateString()',
    'String(new Date(NaN).getTimezoneOffset())', 'new Date(NaN).getFullYear()', "typeof Date.prototype.getYear", "Object.prototype.propertyIsEnumerable.call(Date.prototype, 'getHours')", 'new Date(2026,0,15,10)[Symbol.toPrimitive]("number")',
    'new Date(2026,0,15,10)[Symbol.toPrimitive]("default")', "new Intl.DateTimeFormat('en-US', { dateStyle: 'full', timeStyle: 'long' }).format(new Date(2026,0,15,10))", 'Intl.DateTimeFormat().resolvedOptions().timeZone',
    'new Date(2026,0,15,12).getTimezoneOffset()', 'new Date(2026,6,15,12).getTimezoneOffset()', "(() => { try { Date.prototype.getHours.call({}); return 'no error'; } catch (e) { return e instanceof TypeError; } })()",
    "(() => { try { new Date(Symbol()); return 'no error'; } catch (e) { return e instanceof TypeError; } })()"]) add(e);
  // The app's own test page (Tests/Fixture/server.py, route /dates).
  add(`(() => { var r = {}; r.offset = new Date(2026, 0, 15, 12).getTimezoneOffset(); r.zone = Intl.DateTimeFormat().resolvedOptions().timeZone;
    var a = new Date(2026, 0, 15); r.ctorParts = [a.getFullYear(), a.getMonth(), a.getDate(), a.getHours(), a.getMinutes()];
    var b = new Date('2026-01-15T10:00:00'); r.localString = [b.getDate(), b.getHours()]; var c = new Date('2026-01-15T10:00:00Z'); r.utcStringISO = c.toISOString();
    var d = new Date(2026, 5, 20, 18, 45, 30); d.setHours(0, 0, 0, 0); r.midnight = [d.getFullYear(), d.getMonth(), d.getDate(), d.getHours(), d.getMinutes(), d.getSeconds()];
    var n = 0; var end = new Date(2026, 0, 20); for (var e = new Date(2026, 0, 15); e <= end && n < 100; e.setDate(e.getDate() + 1)) { n++; } r.loopDays = n;
    var f = new Date(2026, 0, 31); f.setMonth(1); r.setMonth = [f.getMonth(), f.getDate()]; var g = new Date(2026, 0, 15, 10, 30);
    r.roundTrip = (new Date(g.getFullYear(), g.getMonth(), g.getDate(), g.getHours(), g.getMinutes()).getTime() === g.getTime());
    r.parseLocal = (Date.parse('2026-01-15T10:00:00') === b.getTime()); r.parseUTC = Date.parse('2026-01-15T10:00:00Z'); r.utc = Date.UTC(2026, 0, 15, 10);
    r.nowDelta = Math.abs(Date.now() - new Date().getTime()) < 2000; r.instance = (new Date() instanceof Date) && (Object.prototype.toString.call(new Date()) === '[object Date]');
    r.typeofCall = typeof Date(); r.fromNumber = new Date(1768471200000).toISOString(); r.copy = new Date(g).getTime() === g.getTime(); r.json = JSON.stringify({d: c}); return JSON.stringify(r); })()`);
  return list;
}

function show(v) {
  if (typeof v === 'number') return Object.is(v, -0) ? '0' : String(v);
  if (Array.isArray(v)) return '[' + v.map(show).join(',') + ']';
  return typeof v === 'string' ? JSON.stringify(v) : String(v);
}

// ---------- child: evaluate everything in this process's zone, with or without the page script ----------
if (process.argv[2] === 'child') {
  const simulated = process.argv[3];
  if (simulated !== 'native') {
    globalThis.window = globalThis;
    new Function('tz', 'lang', shimText())(simulated, 'en-US');
  }
  const out = expressions().map((e) => { try { return show((0, eval)(e)); } catch (err) { return 'threw ' + err.name; } });
  writeFileSync(process.argv[4], JSON.stringify(out));
  process.exit(0);
}

// ---------- parent: compare "phone zone + page script" with "really in that zone" ----------
const phoneZones = (process.env.PHONE_ZONES || 'Europe/Berlin,UTC,Asia/Kolkata,America/Los_Angeles,Pacific/Auckland,America/New_York').split(',');
const simulatedZones = (process.env.SIM_ZONES || 'America/Los_Angeles,America/New_York,Europe/London,Europe/Paris,Asia/Kolkata,Asia/Tokyo,Australia/Sydney,America/Sao_Paulo,UTC,Pacific/Chatham,Asia/Kathmandu,Africa/Cairo').split(',');
const work = mkdtempSync(path.join(tmpdir(), 'devicelab-dates-'));
const run = (zone, mode) => {
  const file = path.join(work, 'out.json');
  const r = spawnSync(process.execPath, [fileURLToPath(import.meta.url), 'child', mode, file], { env: { ...process.env, TZ: zone, LANG: 'en_US.UTF-8', LC_ALL: 'en_US.UTF-8' }, encoding: 'utf8' });
  if (r.status !== 0) throw new Error(`child failed (${zone}, ${mode}): ${r.stderr}`);
  return JSON.parse(readFileSync(file, 'utf8'));
};
const list = expressions();
let total = 0, different = 0;
const examples = [];
for (const simulated of simulatedZones) {
  const truth = run(simulated, 'native');
  for (const phone of phoneZones) {
    const got = run(phone, simulated);
    let bad = 0;
    for (let i = 0; i < list.length; i++) {
      total++;
      if (got[i] !== truth[i]) { bad++; different++; if (examples.length < Number(process.env.SHOW || 40)) examples.push(`[phone ${phone} -> ${simulated}] ${list[i].slice(0, 150)}\n    page script: ${got[i]}\n    real zone:   ${truth[i]}`); }
    }
    console.log(`${bad === 0 ? 'ok  ' : 'DIFF'} phone in ${phone.padEnd(20)} simulating ${simulated.padEnd(20)} ${list.length - bad}/${list.length} identical`);
  }
}
for (const e of examples) console.log(e);
console.log(`\n${total - different} of ${total} comparisons identical, ${different} different (${list.length} expressions, ${simulatedZones.length} simulated zones, ${phoneZones.length} phone zones)`);
rmSync(work, { recursive: true, force: true });
process.exit(different === 0 ? 0 : 1);
