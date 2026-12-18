#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ANDROID_DIR="$ROOT/android"
VARIANT="${1:-debug}"

bash "$ANDROID_DIR/prepare.sh"

cd "$ANDROID_DIR"
if [[ -z "${JAVA_HOME:-}" && -d "/Applications/Android Studio Preview.app/Contents/jbr/Contents/Home" ]]; then
    export JAVA_HOME="/Applications/Android Studio Preview.app/Contents/jbr/Contents/Home"
elif [[ -z "${JAVA_HOME:-}" && -d "/Applications/Android Studio.app/Contents/jbr/Contents/Home" ]]; then
    export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
fi

case "$VARIANT" in
    debug)
        ./gradlew assembleDebug
        APK="$ANDROID_DIR/app/build/outputs/apk/debug/app-debug.apk"
        ;;
    release)
        ./gradlew assembleRelease
        APK="$ANDROID_DIR/app/build/outputs/apk/release/app-release.apk"
        ;;
    *)
        echo "Usage: $0 [debug|release]" >&2
        exit 1
        ;;
esac

echo "Built APK: $APK"
ls -lh "$APK"

if [[ "${FC_ANDROID_INSTALL:-1}" == "1" ]] && command -v adb >/dev/null 2>&1; then
    DEVICE="$(adb devices | awk 'NR>1 && $2=="device" {print $1; exit}')"
    if [[ -n "$DEVICE" ]]; then
        echo "Installing to connected Android device $DEVICE..."
        adb -s "$DEVICE" install -r "$APK"
    else
        echo "No connected Android device found via adb; skipping install."
    fi
fi
