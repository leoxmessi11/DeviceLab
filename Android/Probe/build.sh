#!/usr/bin/env bash
# Builds the DeviceLab Probe app with Google's Android SDK tools only (no Gradle, no extra libraries).
# Needs: ANDROID_HOME with "platforms;android-34" and "build-tools;34.0.0", and a JDK 17.
# Output: build/devicelab-probe.apk (debug-signed with a key made on the spot).
set -euo pipefail
cd "$(dirname "$0")"
SDK="${ANDROID_HOME:?set ANDROID_HOME}"
BT="$SDK/build-tools/${BUILD_TOOLS:-34.0.0}"
JAR="$SDK/platforms/android-34/android.jar"
rm -rf build && mkdir -p build/classes build/dex
"$BT/aapt2" link -o build/base.apk -I "$JAR" --manifest AndroidManifest.xml \
  --min-sdk-version 34 --target-sdk-version 34 --debug-mode
javac -encoding UTF-8 -source 17 -target 17 -Xlint:-options -classpath "$JAR" -d build/classes $(find src -name '*.java')
"$BT/d8" --min-api 34 --lib "$JAR" --output build/dex $(find build/classes -name '*.class')
cp build/base.apk build/unsigned.apk
(cd build/dex && zip -q -j ../unsigned.apk classes.dex)
"$BT/zipalign" -f 4 build/unsigned.apk build/aligned.apk
keytool -genkeypair -keystore build/debug.keystore -storepass android -keypass android -alias debug \
  -dname "CN=DeviceLab test build" -keyalg RSA -keysize 2048 -validity 30 >/dev/null 2>&1
"$BT/apksigner" sign --ks build/debug.keystore --ks-pass pass:android --out build/devicelab-probe.apk build/aligned.apk
"$BT/aapt2" dump badging build/devicelab-probe.apk | head -3
ls -l build/devicelab-probe.apk
