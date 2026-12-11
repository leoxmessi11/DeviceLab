# Time-zone check

The app makes a web page see a simulated time zone, although the iPhone itself is in another one.
The script that does this lives in `Sources/DeviceLab/Services/WebScripts.swift` (between the
`TZ-BEGIN` and `TZ-END` markers).

`run.mjs` takes that exact text out of the Swift file and runs it in Node (a real JavaScript engine):

1. Node is started in "the phone's zone" with the script, and asked about 10,000 date questions
   (building dates from parts and from text, reading parts, changing parts, printing, loops, clock
   changes in spring and autumn, and whether `Date` still behaves like the real one).
2. A second Node is started really in the simulated zone, without the script, and asked the same.
3. Every answer must be identical.

Run it from the project folder (Node 20 or newer, nothing to install):

    node Tests/JS/dates/run.mjs

It ends with a line like `781128 of 781128 comparisons identical, 0 different` and exit code 0.
`PHONE_ZONES` and `SIM_ZONES` (comma-separated zone names) choose other zones; `SHOW=100` prints more
of the differences, if there are any.

One thing is compared loosely, and the script says so where it does it: for dates before 1970 the
zone's *name* in brackets at the end of `toString()` is left out, because engines do not agree with
themselves there. The date, the time and the GMT offset are still compared.

This check runs in Node (V8). The iPhone uses WebKit, so the app's own test (`test15` in
`Tests/DeviceLabTests`) checks the main cases again inside the real web view.
