## Which test runs these files come from

| Files | Test run | Machine |
|---|---|---|
| `qa-report.json`, `genuine/lab-safari-mac.json`, `genuine/lab-safari-simulator.json`, `genuine/lab-simulator-bridge.json`, `genuine/app-tests-mac.txt`, `genuine/bridge-tests-mac.txt` | GitHub run 48863591629 (11 December 2026), finished with success. App tests: 25 test groups, 0 failures. Bridge tests on the Mac: 48 of 48. | GitHub cloud Mac, Xcode, iOS Simulator (Safari 26.2), Safari 27.2 |
| `genuine/lab-desktop.json`, `genuine/lab-android.json`, `genuine/lab-phone.json` | GitHub run 48863589429, job "android" | GitHub Linux machine, 2 processor cores, 7.7 GB memory; Google's Android Emulator, Android 14 |
| `genuine/lab-fleet.json`, `genuine/bridge-tests-linux.txt` | GitHub run 48863589429, job "fleet". This job ended with 2 FAIL (shown below, unchanged). | Same kind of Linux machine |

About the 2 FAIL results in `genuine/lab-fleet.json`: two Android systems asked the bridge for Chrome at the same
moment, and the second one was sent to the Chrome driver before the driver was ready. That was a real bug in
`Host/devicelab_bridge.py`. It is fixed, and a new bridge test covers it (49 of 49 bridge tests pass on the
development machine). **The fix has not been confirmed on Android emulators yet**: the next run (48865671902) was not
started by GitHub, with the message "recent account payments have failed or your spending limit needs to be
increased". Until a new run succeeds, the two results stay FAIL, and "a system disappears and comes back" stays
NOT TESTED for several systems.

