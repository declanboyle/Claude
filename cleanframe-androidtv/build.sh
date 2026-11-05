#!/usr/bin/env bash
# Builds dist/CleanFrame-androidtv.apk using the Ubuntu/Debian Android tool packages:
#   sudo apt install aapt apksigner zipalign dalvik-exchange android-sdk-platform-23 openjdk-17-jdk
set -euo pipefail
cd "$(dirname "$0")"
SDK_JAR=${ANDROID_JAR:-/usr/lib/android-sdk/platforms/android-23/android.jar}
OUT=build; DIST=dist
rm -rf "$OUT"; mkdir -p "$OUT/gen" "$OUT/classes" "$OUT/assets" "$DIST"

# Web app goes in assets/web
cp -r web "$OUT/assets/web"

aapt package -f -M AndroidManifest.xml -S res -I "$SDK_JAR" -J "$OUT/gen" -F "$OUT/base.apk" -A "$OUT/assets"
javac -nowarn -source 8 -target 8 -Xlint:-options -bootclasspath "$SDK_JAR" -d "$OUT/classes" \
  $(find src "$OUT/gen" -name '*.java')
dalvik-exchange --dex --output="$OUT/classes.dex" "$OUT/classes"
( cd "$OUT" && zip -q base.apk classes.dex )
zipalign -f 4 "$OUT/base.apk" "$OUT/aligned.apk"

# Sign with a local key (created once, kept out of git). Keep this file: updates must use the same key.
KEY=${CLEANFRAME_KEYSTORE:-.local/cleanframe.keystore}
if [ ! -f "$KEY" ]; then
  mkdir -p "$(dirname "$KEY")"
  keytool -genkeypair -keystore "$KEY" -storepass cleanframe -keypass cleanframe -alias cleanframe \
    -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=CleanFrame Android TV" >/dev/null
fi
apksigner sign --ks "$KEY" --ks-pass pass:cleanframe --key-pass pass:cleanframe --out "$DIST/CleanFrame-androidtv.apk" "$OUT/aligned.apk"
apksigner verify "$DIST/CleanFrame-androidtv.apk"
ls -lh "$DIST/CleanFrame-androidtv.apk"
