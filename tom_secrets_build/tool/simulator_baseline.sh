#!/usr/bin/env bash
# The golden baseline on real simulators (tsm_i18n1), run by hand on mbp:
#
#   tool/simulator_baseline.sh ios|android [--out <folder>] [--theme light|dark|both]
#
# Runs tom_secrets_mobile's integration_test/baseline_test.dart with
# `flutter drive` on the iOS Simulator (iPhone 16 Pro and iPad Pro 13-inch
# (M4)) or on the Android emulator Pixel_8_API_35 (Pixel 8, API 35), in the
# light and the dark theme, and writes the screenshots to
# <out>/<ios|android>/<device>-<theme>/<screen>.png. <out> is
# tom_secrets_build/golden_baseline by default (then the manifest is written
# again); give a folder under ztmp/ to render a set to compare:
#   dart run tool/compare_baseline.dart compare --rendered <out> --platform ios
# The app runs over a fake GitHub in its own process: no network, demo data.
# Nothing is scheduled; a person starts it.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mobile="$here/../tom_secrets_mobile"
platform="${1:-}"
shift || true
out="$here/golden_baseline"
themes="light dark"
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; shift 2 ;;
    --theme) [ "$2" = both ] && themes="light dark" || themes="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
case "$platform" in
  ios|android) ;;
  *) echo "usage: simulator_baseline.sh ios|android [--out <folder>] [--theme light|dark|both]" >&2; exit 2 ;;
esac

drive() { # <device id> <set folder>
  echo "== $2"
  rm -rf "$2"
  (cd "$mobile" && TSM_BASELINE_OUT="$2" flutter drive \
    --driver=test_driver/integration_test.dart \
    --target=integration_test/baseline_test.dart \
    -d "$1")
  echo "   $(ls "$2" | wc -l | tr -d ' ') screenshots"
}

udid_of() { # <exact simulator name>
  xcrun simctl list devices available -j | python3 -c '
import json, sys
name = sys.argv[1]
for runtime, devices in json.load(sys.stdin)["devices"].items():
    for d in devices:
        if d["name"] == name and d["isAvailable"]:
            print(d["udid"]); sys.exit(0)
sys.exit(1)' "$1"
}

if [ "$platform" = ios ]; then
  for entry in "iphone-16-pro|iPhone 16 Pro" "ipad-pro-13|iPad Pro 13-inch (M4)"; do
    slug="${entry%%|*}"; name="${entry#*|}"
    udid="$(udid_of "$name")" || { echo "no simulator named $name" >&2; exit 1; }
    xcrun simctl boot "$udid" 2>/dev/null || true
    xcrun simctl bootstatus "$udid" -b >/dev/null
    for theme in $themes; do
      xcrun simctl ui "$udid" appearance "$theme"
      drive "$udid" "$out/ios/$slug-$theme"
    done
    xcrun simctl ui "$udid" appearance light
  done
else
  sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
  adb="$sdk/platform-tools/adb"
  avd=Pixel_8_API_35
  # An emulator that is up answers as `device`; a stale entry of one that
  # died stays `offline` and is passed over.
  running() { "$adb" devices | awk '/^emulator-[0-9]+\tdevice$/{print $1; exit}'; }
  started=""
  if [ -z "$(running)" ]; then
    "$sdk/emulator/emulator" -avd "$avd" -no-snapshot -no-audio -no-boot-anim >/dev/null 2>&1 &
    started=$!
  fi
  until [ -n "$(running)" ]; do sleep 2; done
  serial="$(running)"
  until [ "$("$adb" -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do sleep 2; done
  for theme in $themes; do
    [ "$theme" = dark ] && night=yes || night=no
    "$adb" -s "$serial" shell cmd uimode night "$night" >/dev/null
    drive "$serial" "$out/android/pixel-8-$theme"
  done
  "$adb" -s "$serial" shell cmd uimode night no >/dev/null
  if [ -n "$started" ]; then "$adb" -s "$serial" emu kill >/dev/null 2>&1 || true; fi
fi

if [ "$out" = "$here/golden_baseline" ]; then
  (cd "$here" && dart run tool/compare_baseline.dart manifest)
fi
