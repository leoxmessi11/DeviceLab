#!/usr/bin/env bash
# Builds the DeviceLab Probe app with Google's Android SDK tools only (no Gradle).
# One outside library: Google's Play services client for activity recognition (play-services-location and the three
# Play services parts it needs), downloaded from Google's Maven repository and checked against the SHA-256 recorded
# when it was reviewed (see Docs/NATIVE_LAB.md). The few AndroidX/Kotlin helpers it calls are stand-ins in compat/.
# Needs: ANDROID_HOME with "platforms;android-34" and "build-tools;34.0.0", and a JDK 17.
# Output: build/devicelab-probe.apk (debug-signed with a key made on the spot).
set -euo pipefail
cd "$(dirname "$0")"
SDK="${ANDROID_HOME:?set ANDROID_HOME}"
BT="$SDK/build-tools/${BUILD_TOOLS:-34.0.0}"
JAR="$SDK/platforms/android-34/android.jar"
rm -rf build && mkdir -p build/classes build/dex build/gms build/gen

# Google Play services client libraries: download, check the reviewed fingerprint, unpack
GMS_URL=https://dl.google.com/dl/android/maven2/com/google/android/gms
while read -r name ver sum; do
  f="build/gms/$name.aar"
  [ -f "${GMS_CACHE:-/nonexistent}/$name-$ver.aar" ] && cp "$GMS_CACHE/$name-$ver.aar" "$f" \
    || curl -sSf --retry 3 -o "$f" "$GMS_URL/$name/$ver/$name-$ver.aar"
  echo "$sum  $f" | sha256sum -c - >/dev/null || { echo "$name $ver does not match its reviewed fingerprint"; exit 1; }
  mkdir -p "build/gms/$name" && (cd "build/gms/$name" && unzip -q -o "../$name.aar")
done <<'LIST'
play-services-location 21.3.0 d5024384d5bf66c75edf353d95eb8e7b5bf64483138474c6e2e93e2c2394f842
play-services-tasks 18.2.0 7f2aaa8f502068eaf54356ca92aec04271d6e7c416c52c45c0d23440fcbd1654
play-services-basement 18.4.0 ce5c936fd66814b3602f5c6a5e929911ff973d4b05f6de9996da596bef97cad2
play-services-base 18.5.0 59a5c0c2da12311d75d965ce1f419498536b1a167fb28ff7dfc2dfd9cefa4157
LIST
GMS_JARS=$(ls build/gms/*/classes.jar | tr '\n' ':')
"$BT/aapt2" compile --dir build/gms/play-services-basement/res -o build/gms/basement-res.zip
"$BT/aapt2" compile --dir build/gms/play-services-base/res -o build/gms/base-res.zip
"$BT/aapt2" link -o build/base.apk -I "$JAR" --manifest AndroidManifest.xml \
  --min-sdk-version 34 --target-sdk-version 34 --debug-mode --auto-add-overlay \
  -R build/gms/basement-res.zip -R build/gms/base-res.zip \
  --extra-packages com.google.android.gms.common:com.google.android.gms.base --java build/gen
javac -encoding UTF-8 -source 17 -target 17 -Xlint:-options -nowarn -classpath "$JAR:$GMS_JARS" -d build/classes \
  $(find src compat build/gen -name '*.java')
"$BT/d8" --min-api 34 --lib "$JAR" --output build/dex $(find build/classes -name '*.class') build/gms/*/classes.jar 2>&1 \
  | grep -v -E "^Warning|Missing class|^  " | head -20 || true
cp build/base.apk build/unsigned.apk
(cd build/dex && zip -q -j ../unsigned.apk classes*.dex)
"$BT/zipalign" -f 4 build/unsigned.apk build/aligned.apk
keytool -genkeypair -keystore build/debug.keystore -storepass android -keypass android -alias debug \
  -dname "CN=DeviceLab test build" -keyalg RSA -keysize 2048 -validity 30 >/dev/null 2>&1
"$BT/apksigner" sign --ks build/debug.keystore --ks-pass pass:android --out build/devicelab-probe.apk build/aligned.apk
"$BT/aapt2" dump badging build/devicelab-probe.apk | head -3
ls -l build/devicelab-probe.apk
