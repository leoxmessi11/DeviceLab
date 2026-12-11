# Your computer as the "device host" (real Android phones with apps)

DeviceLab on your iPhone is the control center. iOS can't run Android apps, and no app can make
real phones inside an iPhone. So the real phones live on your computer (or are real phones plugged
into it). A free program, **Appium**, lets DeviceLab remote-control them over your Wi-Fi.

What you get for each DeviceLab device:

- a genuine Android system (an Android emulator from Google, or your own Android phone),
- every app working as on a normal phone: Play Store, sign-ups, logins, notifications,
- the device's language and GPS position applied on that phone (switch in the device settings),
- a live picture of the phone's screen on your iPhone that you can tap, swipe and type into,
- Claude able to do the same with the `phone` command ("on device 2, open Settings and turn on dark mode").

## What you need

- A Windows, Mac or Linux computer with at least 16 GB of memory for 4 emulators (8 GB is enough for 1-2).
- About 40 GB of free disk.
- Your iPhone and the computer on the same Wi-Fi.

## Step 1. Install Android Studio (gives you the emulator and `adb`)

1. Download Android Studio from developer.android.com/studio and install it with the default options.
2. Open it, choose **More Actions → Virtual Device Manager → Create device**.
3. Make one virtual phone per DeviceLab device you want, for example:
   - "Pixel 9 Pro" for device 4, "Pixel 8" (Samsung/vivo/Xiaomi are not offered by Google; pick a phone with a similar screen size) for devices 2, 3 and 5.
   - System image: pick one **with Google Play** (the Play Store logo) so you can install apps.
4. Start each one with the ▶ button. Sign in to Google Play on each one, like a new phone.

Real Android phone instead? On the phone: **Settings → About phone → tap "Build number" 7 times**, then
**Settings → Developer options → USB debugging: on**. Plug it into the computer and tap **Allow**.

## Step 2. Install Appium (pinned to the checked versions)

1. Install Node.js 22 or newer from nodejs.org (the "LTS" button).
2. Copy the folder `Tests/AndroidLab/appium` from this project to your computer (for example `C:\devicelab-host`).
3. Open a terminal in that folder and run:

   ```
   npm ci --ignore-scripts
   ```

   This installs exactly Appium 4.1.0 and its Android driver 10.8.1, the versions that passed two safety checks.

## Step 3. Find each phone's serial

In a terminal:

```
adb devices
```

You see lines like `emulator-5554  device` and `emulator-5556  device`. Each serial is one phone.
(`adb` is in `%LOCALAPPDATA%\Android\Sdk\platform-tools` on Windows.)

## Step 4. Start Appium for your iPhone

Find the computer's IP address (Windows: `ipconfig`, look for "IPv4 Address", e.g. 192.168.1.20). Then, in the folder from step 2:

```
npx appium --address 192.168.1.20 --port 4723
```

Keep that window open while you use the phones. Close it (Ctrl+C) when you are done.

Safety: anyone on your Wi-Fi who knows this address could control the phones while Appium runs.
Only run it on your home network, and stop it when you are not using it.

## Step 5. Link the phones in DeviceLab

On the iPhone, for each device: open the device → slider button (settings) → **Android phone with apps**:

- **Appium address:** `http://192.168.1.20:4723` (your computer's IP)
- **Phone serial:** the serial from step 3 (e.g. `emulator-5556`), a different one for each device
- **Give the phone this device's language and GPS position:** on, if you want that

Save, then open the device → **⋯ → Android phone with apps → Connect**. The first time, iOS asks to
allow DeviceLab on the local network: tap **Allow**.

Or tell Claude: "Link device 3 to the phone at http://192.168.1.20:4723, serial emulator-5556".

## Good to know

- **Use emulators or a test phone.** Appium installs two small helper apps on the phone (its keyboard
  helper and "Appium Settings") that have wide permissions. They are open source, but don't put them
  on a phone with your private data.
- **What websites and apps see** from these phones is the real phone: its model, Android version,
  network and IP address, and sensors. DeviceLab only changes the language and the GPS position
  (as a test location of that phone). For a different IP address per phone, set a proxy or VPN
  inside each phone's own Wi-Fi settings.
- **Time zone:** Android keeps its own. Change it in each phone's Settings → System → Date & time.
- **Five phones at once** needs a strong computer (about 3-4 GB of memory per emulator). Real phones
  plugged in by USB use almost none of the computer's memory.
- **Not on the same Wi-Fi?** Use a device cloud that offers Appium (for example BrowserStack or
  Sauce Labs): put their Appium address in "Appium address" and your user name and access key below it.
  Check their terms first.
