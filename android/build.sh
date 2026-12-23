#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ANDROID_DIR="$ROOT/android"
APP_ID="studio.filmcomputer.android"
REQUESTED_VARIANT="${1:-}"
DEVICE=""
INSTALLED_VARIANT=""

if [[ -n "$REQUESTED_VARIANT" && "$REQUESTED_VARIANT" != "debug" && "$REQUESTED_VARIANT" != "release" ]]; then
    echo "Usage: $0 [debug|release]" >&2
    exit 1
fi

if [[ "${FC_ANDROID_INSTALL:-1}" == "1" ]] && command -v adb >/dev/null 2>&1; then
    DEVICE="$(adb devices | awk 'NR>1 && $2=="device" {print $1; exit}')"
    if [[ -n "$DEVICE" ]]; then
        PKG_DUMP="$(adb -s "$DEVICE" shell dumpsys package "$APP_ID" 2>/dev/null || true)"
        if printf '%s\n' "$PKG_DUMP" | grep -q "Package \[$APP_ID\]"; then
            if printf '%s\n' "$PKG_DUMP" | grep -Eq '^[[:space:]]*(pkgFlags|flags)=\[.*[[:space:]]DEBUGGABLE([[:space:]]|\])'; then
                INSTALLED_VARIANT="debug"
            else
                INSTALLED_VARIANT="release"
            fi
        fi
    fi
fi

if [[ -z "$REQUESTED_VARIANT" ]]; then
    if [[ -n "$INSTALLED_VARIANT" ]]; then
        VARIANT="$INSTALLED_VARIANT"
        echo "Matched installed '$INSTALLED_VARIANT' variant on $DEVICE to preserve in-place upgrades and app data."
    else
        VARIANT="debug"
    fi
else
    VARIANT="$REQUESTED_VARIANT"
    if [[ -n "$INSTALLED_VARIANT" && "$INSTALLED_VARIANT" != "$VARIANT" && "${FC_ANDROID_ALLOW_VARIANT_SWITCH:-0}" != "1" ]]; then
        cat >&2 <<EOF
Error: connected device $DEVICE already has a '$INSTALLED_VARIANT' build of $APP_ID installed,
but you requested '$VARIANT'.

Switching between 'debug' and 'release' risks breaking in-place upgrades (Android blocks
updating a release build to debug without uninstalling, and uninstalling wipes app-private
Library/Frames data and clears MediaStore file ownership).

Safe options:
  - Build and update in place with the matching variant:
      bash android/build.sh $INSTALLED_VARIANT
  - Build '$VARIANT' without installing to $DEVICE:
      FC_ANDROID_INSTALL=0 bash android/build.sh $VARIANT
  - Override this guard intentionally (make sure Pictures/Film Computer is backed up):
      FC_ANDROID_ALLOW_VARIANT_SWITCH=1 bash android/build.sh $VARIANT
EOF
        exit 1
    fi
fi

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
esac

echo "Built APK: $APK"
ls -lh "$APK"

if [[ "${FC_ANDROID_INSTALL:-1}" == "1" ]] && command -v adb >/dev/null 2>&1; then
    if [[ -z "$DEVICE" ]]; then
        DEVICE="$(adb devices | awk 'NR>1 && $2=="device" {print $1; exit}')"
    fi
    if [[ -n "$DEVICE" ]]; then
        echo "Installing '$VARIANT' APK in place to connected Android device $DEVICE..."
        if ! adb -s "$DEVICE" install -r "$APK"; then
            echo "In-place install failed. Do NOT run 'adb uninstall' unless your Pictures/Film Computer folder and .film.json edits are backed up." >&2
            exit 1
        fi
    else
        echo "No connected Android device found via adb; skipping install."
    fi
fi
