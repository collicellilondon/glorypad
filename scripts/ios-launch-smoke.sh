#!/usr/bin/env bash
set -euo pipefail
ROOT="${CM_BUILD_DIR:-$(pwd)}"
OUT="$ROOT/build/ios-launch-diagnostics"
DERIVED="$ROOT/build/ios-launch-derived"
mkdir -p "$OUT"
cd "$ROOT"
if [[ -d ios/App/App.xcworkspace ]]; then
    XC=(-workspace ios/App/App.xcworkspace)
else
    XC=(-project ios/App/App.xcodeproj)
fi
xcrun simctl list devices available -j > "$OUT/devices.json"
DEVICE=$(python3 - "$OUT/devices.json" <<'PY'
import json,sys
data=json.load(open(sys.argv[1]))
for runtime,devices in reversed(list(data["devices"].items())):
    for d in devices:
        if d.get("isAvailable", True) and d["name"].startswith("iPhone"):
            print(d["udid"])
            sys.exit(0)
raise SystemExit("No available iPhone simulator")
PY
)
echo "Using iPhone simulator $DEVICE"
xcodebuild "${XC[@]}" -scheme App -configuration Release -destination "id=$DEVICE" -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO build > "$OUT/xcodebuild.log" 2>&1 || { tail -n 120 "$OUT/xcodebuild.log"; exit 1; }
APP=$(find "$DERIVED/Build/Products/Release-iphonesimulator" -maxdepth 1 -name '*.app' -print -quit)
test -n "$APP"
echo "Simulator application: $APP"
xcrun simctl boot "$DEVICE" || true
xcrun simctl bootstatus "$DEVICE" -b
xcrun simctl install "$DEVICE" "$APP"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist"
APP_DATA=$(xcrun simctl get_app_container "$DEVICE" "$BUNDLE_ID" data)
QA_REPORT="$APP_DATA/Library/Caches/GloryPadAudioQA.json"
QA_PROGRESS="$APP_DATA/Library/Caches/GloryPadAudioQA-progress.txt"
rm -f "$QA_REPORT" "$QA_PROGRESS"
LAUNCH=$(xcrun simctl launch --terminate-running-process "$DEVICE" "$BUNDLE_ID" --glorypad-audio-qa) || { echo "Simulator launch failed"; exit 1; }
echo "$LAUNCH" | tee "$OUT/launch.txt"
PID=$(echo "$LAUNCH" | awk '{print $NF}')
if [[ ! "$PID" =~ ^[0-9]+$ ]]; then echo "No launch PID returned"; exit 1; fi
for t in 1 2 3; do
    sleep 5
    if ! kill -0 "$PID" 2>/dev/null; then
        echo "App process $PID exited within $((t * 5)) seconds."
        xcrun simctl spawn "$DEVICE" log show --last 2m --predicate 'process == "App" OR process == "GloryPad"' --style compact > "$OUT/runtime.log" 2>&1 || true
        tail -n 100 "$OUT/runtime.log"
        exit 1
    fi
done
# Xcode 27 simulators can expose multiple LCD displays.
# Try the default, and select the primary display explicitly when required.
if ! xcrun simctl io "$DEVICE" screenshot "$OUT/launch.png" > "$OUT/screenshot.log" 2>&1; then
    cat "$OUT/screenshot.log"
    if grep -q 'Cannot choose between' "$OUT/screenshot.log"; then
        DISPLAY_ID=$(sed -nE 's/^[[:space:]]*--display=([0-9]+).*\(primary\).*/\1/p' "$OUT/screenshot.log" | head -n1)
        if [[ -z "$DISPLAY_ID" ]]; then
            DISPLAY_ID=$(sed -nE 's/^[[:space:]]*--display=([0-9]+).*/\1/p' "$OUT/screenshot.log" | head -n1)
        fi
        test -n "$DISPLAY_ID"
        xcrun simctl io "$DEVICE" screenshot --display="$DISPLAY_ID" "$OUT/launch.png"
    else
        echo "Unable to capture simulator screenshot"
        exit 1
    fi
fi
test -s "$OUT/launch.png"
kill -0 "$PID"
xcrun simctl spawn "$DEVICE" log show --last 2m --predicate 'process == "App" OR process == "GloryPad"' --style compact > "$OUT/runtime.log" 2>&1 || true
echo "PASS: GloryPad stayed alive for 15 seconds after native simulator launch."
# The simulator may spend extra time initializing its first audio device.
# Keep the existing 15s launch/screenshot gate, then await the real result
# for at most 30 additional seconds; never pass a missing report.
for try in {1..10}; do
    [[ -s "$QA_REPORT" ]] && break
    kill -0 "$PID" 2>/dev/null || break
    sleep 3
done
if [[ -s "$QA_PROGRESS" ]]; then
    cp "$QA_PROGRESS" "$OUT/native-audio-qa-progress.txt"
    cat "$OUT/native-audio-qa-progress.txt"
fi
if [[ ! -s "$QA_REPORT" ]]; then
    echo "Native AVAudioPlayer QA report missing after timeout: $QA_REPORT"
    if command -v sample >/dev/null 2>&1 && kill -0 "$PID" 2>/dev/null; then
        sample "$PID" 2 1 -file "$OUT/native-audio-qa-hang.sample.txt" || true
    fi
    xcrun simctl spawn "$DEVICE" log show --last 3m --predicate 'process == "App" OR process == "GloryPad"' --style compact > "$OUT/runtime.log" 2>&1 || true
    tail -n 100 "$OUT/runtime.log" || true
    xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" || true
    exit 1
fi
cp "$QA_REPORT" "$OUT/native-audio-qa.json"
xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" || true
python3 - "$OUT/native-audio-qa.json" <<'PY'
import json,sys
report=json.load(open(sys.argv[1]))
required={
    "initialGainZero", "firstPlaying", "nativeLoopEnabled",
    "firstPlayheadAdvanced", "firstTargetReached", "nativeLoopWrapped",
    "secondInitialGainZero", "overlapPlaying", "secondNativeLoopEnabled",
    "crossfadeComplete", "rapidTailsPreserved", "rapidTailsReleased", "stopCompleted", "playbackSession"
}
print(json.dumps(report, indent=2, ensure_ascii=False))
checks=report.get("checks", {})
if report.get("schema") != 1 or report.get("passed") is not True or any(checks.get(k) is not True for k in required):
    raise SystemExit("Native AVAudioPlayer simulator QA failed")
measured=report.get("measurements", {})
if (measured.get("entryFadeSeconds"), measured.get("crossfadeSeconds"), measured.get("stopFadeSeconds")) != (2.0,2.2,1.5):
    raise SystemExit("Unexpected native fade durations")
print("PASS: Packaged native C/E playback, zero-volume entry, loop wrap, crossfade and stop.")
PY
