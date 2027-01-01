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
# Prefer a conventional phone (not the new dual-display Duo simulator)
# and try another device if CoreSimulator cannot finish data migration.
python3 - "$OUT/devices.json" > "$OUT/simulator-candidates.txt" <<'PY'
import json,sys
data=json.load(open(sys.argv[1]))
candidates=[]
for runtime,devices in data["devices"].items():
    for d in devices:
        name=d.get("name","")
        if d.get("isAvailable",True) and name.startswith("iPhone"):
            candidates.append((d.get("state")!="Booted","Duo" in name,"Pro Max" in name, runtime, name, d["udid"]))
for row in sorted(candidates):
    print(row[-1])
if not candidates:
    raise SystemExit("No available iPhone simulator")
PY
xcodebuild "${XC[@]}" -scheme App -configuration Release -destination "generic/platform=iOS Simulator" -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO build > "$OUT/xcodebuild.log" 2>&1 || { tail -n 120 "$OUT/xcodebuild.log"; exit 1; }
APP=$(find "$DERIVED/Build/Products/Release-iphonesimulator" -maxdepth 1 -name '*.app' -print -quit)
test -n "$APP"
echo "Simulator application: $APP"
DEVICE=""
attempt=0
while IFS= read -r candidate; do
    [[ -n "$candidate" ]] || continue
    attempt=$((attempt+1))
    [[ "$attempt" -le 3 ]] || break
    echo "Booting iPhone simulator candidate $attempt: $candidate"
    xcrun simctl boot "$candidate" || true
    bootlog="$OUT/boot-$attempt.log"
    if python3 - "$candidate" <<'PY' 2>&1 | tee "$bootlog"
import subprocess,sys
try:
    subprocess.run(["xcrun","simctl","bootstatus",sys.argv[1],"-b"],check=True,timeout=270)
except (subprocess.CalledProcessError,subprocess.TimeoutExpired) as err:
    print("Simulator boot failed:",err,flush=True)
    raise SystemExit(1)
PY
    then
        if ! grep -q 'Data Migration Failed' "$bootlog"; then
            DEVICE="$candidate"
            break
        fi
    fi
    echo "Candidate $candidate failed to boot or migrate data, trying another"
    xcrun simctl shutdown "$candidate" || true
done < "$OUT/simulator-candidates.txt"
if [[ -z "$DEVICE" ]]; then
    echo "All selected iPhone simulators failed to boot; native audio QA cannot run."
    exit 1
fi
echo "Using iPhone simulator $DEVICE"
xcrun simctl install "$DEVICE" "$APP"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist"
APP_DATA=$(xcrun simctl get_app_container "$DEVICE" "$BUNDLE_ID" data)
QA_REPORT="$APP_DATA/Library/Caches/GloryPadOfflineAudioQA.json"
QA_PROGRESS="$APP_DATA/Library/Caches/GloryPadOfflineAudioQA-progress.txt"
rm -f "$QA_REPORT" "$QA_PROGRESS"
# First confirm ordinary app startup (no pad selected).
LAUNCH=$(xcrun simctl launch --terminate-running-process "$DEVICE" "$BUNDLE_ID") || { echo "Simulator launch failed"; exit 1; }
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
# The second process uses a simulator-only UIViewController without a
# WebView, native playback plugin, AVAudioSession or real output device.
# Its engine is configured in .offline manual rendering before engine.start.
xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" || true
QA_LAUNCH=$(xcrun simctl launch --terminate-running-process "$DEVICE" "$BUNDLE_ID" --glorypad-audio-offline-qa)
echo "$QA_LAUNCH" | tee "$OUT/offline-launch.txt"
QA_PID=$(echo "$QA_LAUNCH" | awk '{print $NF}')
if [[ ! "$QA_PID" =~ ^[0-9]+$ ]]; then echo "No offline QA PID returned"; exit 1; fi
# Allow up to 600 seconds for all 48 packaged AAC files, each full loop
# rendered to PCM. A missing report can never pass the build.
for try in {1..200}; do
    [[ -s "$QA_REPORT" ]] && break
    kill -0 "$QA_PID" 2>/dev/null || break
    sleep 3
done
if [[ -s "$QA_PROGRESS" ]]; then
    cp "$QA_PROGRESS" "$OUT/offline-audio-qa-progress.txt"
    cat "$OUT/offline-audio-qa-progress.txt"
fi
if [[ ! -s "$QA_REPORT" ]]; then
    echo "Offline AVAudioEngine PCM report missing after timeout: $QA_REPORT"
    if command -v sample >/dev/null 2>&1 && kill -0 "$QA_PID" 2>/dev/null; then
        sample "$QA_PID" 2 1 -file "$OUT/offline-audio-qa-hang.sample.txt" || true
    fi
    xcrun simctl spawn "$DEVICE" log show --last 3m --predicate 'process == "App" OR process == "GloryPad"' --style compact > "$OUT/offline-runtime.log" 2>&1 || true
    tail -n 100 "$OUT/offline-runtime.log" || true
    xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" || true
    exit 1
fi
cp "$QA_REPORT" "$OUT/offline-audio-qa.json"
xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" || true
python3 - "$OUT/offline-audio-qa.json" <<'PY'
import json,sys
report=json.load(open(sys.argv[1]))
required={
    "manualOffline", "referenceAudible", "entryPCM", "actualLoopPCM",
    "crossfadePCM", "rapidTailsPreserved", "rapidTailsReleased",
    "masterPCM", "stopPCM", "studioStreamLoop", "warmStreamLoop",
    "longBankRapid", "longBankTailsReleased", "poolBound", "all48StreamedLoops", "seamCacheBound"
}
print(json.dumps(report, indent=2, ensure_ascii=False))
checks=report.get("checks", {})
if report.get("schema") != 3 or report.get("mode") != "offline-manual-rendering-streamed" or report.get("passed") is not True or any(checks.get(k) is not True for k in required):
    raise SystemExit("Offline native AVAudioEngine PCM QA failed")
m=report.get("measurements", {})
if (m.get("entryFadeSeconds"),m.get("crossfadeSeconds"),m.get("stopFadeSeconds"),m.get("controlIntervalSeconds")) != (2.0,2.2,1.5,0.01):
    raise SystemExit("Unexpected offline fade timings")
if m.get("peakPCMBufferBytes", 999999999) > m.get("pcmPoolHardLimitBytes", 0):
    raise SystemExit("PCM buffer pool exceeded bounded allocation")
if m.get("all48Count") != 48 or len(m.get("all48Loops", {})) != 48 or not all(x.get("passed") is True for x in m["all48Loops"].values()):
    raise SystemExit("Every one of the 48 packaged AAC loops must pass")
if m.get("seamConditioningSeconds") != 0.015:
    raise SystemExit("Unexpected loop seam edge duration")
print("PASS: Actual streamed AAC PCM envelope, all 48 full source loops, rapid tails, master, stop, seam fidelity and bounded buffer pool.")
print("Physical output and screen-locked playback are NOT covered by offline QA.")
PY

# Store gallery evidence: use the very same compiled Release simulator app,
# on a real 13-inch iPad simulator. No changes to the shipped app or assets.
xcrun simctl shutdown "$DEVICE" || true
IPAD=$(python3 - "$OUT/devices.json" <<'PYIPAD'
import json,sys
matches=[]
for runtime,devices in json.load(open(sys.argv[1]))["devices"].items():
    for d in devices:
        name=d.get("name","")
        if d.get("isAvailable",True) and "iPad Pro" in name and "13-inch" in name:
            matches.append((d.get("state")=="Booted",runtime,name,d["udid"]))
if not matches:
    raise SystemExit("No 13-inch iPad Pro simulator available")
print(sorted(matches,reverse=True)[0][-1])
PYIPAD
)
echo "13-inch iPad simulator: $IPAD"
xcrun simctl boot "$IPAD" || true
python3 - "$IPAD" <<'PYBOOT'
import subprocess,sys
subprocess.run(["xcrun","simctl","bootstatus",sys.argv[1],"-b"],check=True,timeout=270)
PYBOOT
xcrun simctl status_bar "$IPAD" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
xcrun simctl install "$IPAD" "$APP"
IPAD_LAUNCH=$(xcrun simctl launch --terminate-running-process "$IPAD" "$BUNDLE_ID")
echo "$IPAD_LAUNCH" | tee "$OUT/ipad-launch.txt"
IPAD_PID=$(echo "$IPAD_LAUNCH" | awk '{print $NF}')
[[ "$IPAD_PID" =~ ^[0-9]+$ ]]
for wait_seconds in 20 30 30; do
    sleep "$wait_seconds"
    kill -0 "$IPAD_PID"
    xcrun simctl io "$IPAD" screenshot "$OUT/ipad13-$(date +%s).png"
done
xcrun simctl io "$IPAD" screenshot "$OUT/ipad13-live.png"
xcrun simctl spawn "$IPAD" log show --last 3m --predicate 'process == "App" OR process == "GloryPad"' --style compact > "$OUT/ipad-runtime.log" 2>&1 || true
python3 - "$OUT/ipad13-live.png" <<'PYPNG'
import struct,sys
with open(sys.argv[1],"rb") as f:
    header=f.read(24)
assert header[:8]==b"\x89PNG\r\n\x1a\n"
w,h=struct.unpack(">II",header[16:24])
print("Actual iPad portrait screenshot:",w,h)
if (w,h) not in [(2064,2752),(2048,2732)]:
    raise SystemExit("Wrong 13-inch iPad portrait capture dimensions")
PYPNG
xcrun simctl terminate "$IPAD" "$BUNDLE_ID" || true
xcrun simctl shutdown "$IPAD" || true
echo "PASS: 13-inch iPad native launch screenshot saved for manual gallery inspection."
