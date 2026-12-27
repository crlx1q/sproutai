#!/usr/bin/env bash
# Build a separate ARM64 QA package, with the real Flutter application and Rust FFI.
# Linux/macOS, Flutter 3.35.4, NDK 28.2, Android SDK 36, JDK 21, Gradle 8.12.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ANDROID_HOME:?Set ANDROID_HOME to the installed Android SDK}"
: "${FLUTTER_ROOT:?Set FLUTTER_ROOT to the Flutter SDK root}"
export PATH="$FLUTTER_ROOT/bin:$PATH"
if [[ "${SPROUT_ORIGINAL_ID:-0}" != 0 ]]; then
  echo "This script only builds a separate QA package." >&2
  exit 2
fi
if [[ "${SPROUT_USE_PREBUILT:-0}" != 1 ]]; then
  bash tools/build-core.sh android
fi
test -s app/android/app/src/main/jniLibs/arm64-v8a/libsprout_core.so
cd app
flutter pub get
version=$(sed -n 's/^version:[[:space:]]*//p' pubspec.yaml | tr -d '\r')
out="$PWD/build/app/intermediates/flutter/release"
mkdir -p "$out"
encode() { printf '%s' "$1" | base64 | tr -d '\r\n'; }
defines=$(encode 'SPROUT_LOCAL_NOTIFICATIONS=true')
if [[ -n "${API_URL:-}" ]]; then
  case "$API_URL" in
    https://*) ;;
    http://127.0.0.1:*|http://10.0.2.2:*) export SPROUT_LOCAL_HTTP=1 ;;
    *) echo "Use an HTTPS endpoint, or a loopback URL for a local build." >&2; exit 2 ;;
  esac
  defines="$defines,$(encode "API_URL=$API_URL")"
fi
# Two steps keep peak memory down. Do not reuse a stale AOT build after an error.
flutter assemble --depfile "$out/flutter_build.d" --output "$out" \
  -dTargetFile=lib/main.dart -dTargetPlatform=android -dBuildMode=release \
  -dTreeShakeIcons=true -dDartDefines="$defines" -dAndroidArchs=android-arm64 \
  -dMinSdkVersion=24 android_aot_bundle_release_android-arm64
test -s "$out/arm64-v8a/app.so"
cd android
saved=$(mktemp)
has_previous=0
if [[ -f local.properties ]]; then
  cp local.properties "$saved"
  has_previous=1
fi
restore() {
  if [[ $has_previous == 1 ]]; then cp "$saved" local.properties; else rm -f local.properties; fi
  rm -f "$saved"
}
trap restore EXIT
cat >local.properties <<PROPERTIES
sdk.dir=$ANDROID_HOME
flutter.sdk=$FLUTTER_ROOT
flutter.buildMode=release
flutter.versionName=${version%+*}
flutter.versionCode=${version##*+}
PROPERTIES
options=()
if [[ "${SPROUT_SKIP_ANDROID_LINT:-0}" == 1 ]]; then
  options+=(-x :app:lintVitalRelease -x :app:lintVitalAnalyzeRelease -x :app:lintVitalReportRelease)
fi
gradle -I ../../tools/android-compat.gradle --console=plain --no-daemon \
  -Ptarget-platform=android-arm64 -Psplit-per-abi=true -Pdart-defines="$defines" \
  -Ptarget=lib/main.dart -Ptree-shake-icons=true \
  :app:assembleRelease -x :app:compileFlutterBuildRelease
find ../build/app/outputs -name '*arm64*v8a*release.apk' -print
