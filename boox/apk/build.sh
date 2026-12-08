#!/bin/sh
# Builds "KOReader Kindle" — a second, independent copy of official KOReader for Onyx Boox:
#   * package org.koreader.kindle, label "KOReader Kindle" (installs next to stock KOReader)
#   * its own data folder /sdcard/koreader-kindle (settings, plugins, patches)
#   * RECORD_AUDIO permission (voice input in the AI assistant)
#   * Boox Go 6 Gen II fixes: detected as an Onyx e-ink device, frontlight + warm light via Onyx SDK (0..32)
#
# Needs: java 17+, apktool 3.x (apktool.jar), Android build-tools (zipalign, apksigner), curl, patch.
# Usage:  APKTOOL=~/apktool.jar BUILD_TOOLS=~/Library/Android/sdk/build-tools/35.0.0 sh build.sh
set -eu
VER=${KOREADER_VERSION:-v2026.07.1}          # the patch is made against this exact release
ARCH=${ARCH:-arm64}
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$HERE/work}
APKTOOL=${APKTOOL:?set APKTOOL=/path/to/apktool.jar}
BT=${BUILD_TOOLS:?set BUILD_TOOLS=/path/to/android/build-tools/<version>}
KS=${KEYSTORE:-$HOME/.android/debug.keystore}  # keep the same keystore for updates (install -r)

mkdir -p "$WORK" && cd "$WORK"
APK=koreader-android-$ARCH-$VER.apk
[ -f "$APK" ] || curl -fL -o "$APK" "https://github.com/koreader/koreader/releases/download/$VER/$APK"
rm -rf dec && java -jar "$APKTOOL" d -f -o dec "$APK"
( cd dec && patch -p1 < "$HERE/koreader-kindle.patch" )
java -jar "$APKTOOL" b -o unsigned.apk dec
"$BT/zipalign" -f -p 4 unsigned.apk aligned.apk
if [ ! -f "$KS" ]; then
    mkdir -p "$(dirname "$KS")"
    keytool -genkeypair -keystore "$KS" -storepass android -keypass android -alias androiddebugkey \
        -dname "CN=Android Debug,O=Android,C=US" -keyalg RSA -validity 10000
fi
"$BT/apksigner" sign --ks "$KS" --ks-pass pass:android --key-pass pass:android --out koreader-kindle.apk aligned.apk
echo
echo "Built: $WORK/koreader-kindle.apk"
echo "Install:  adb install -r koreader-kindle.apk"
echo "Then:     adb shell pm grant org.koreader.kindle android.permission.RECORD_AUDIO"
echo "          adb shell settings put global hidden_api_policy 1   # Onyx frontlight/e-ink APIs"
