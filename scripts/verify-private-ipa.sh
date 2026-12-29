#!/bin/bash
set -euo pipefail
IPA_PATH="$1"
OUT="$CM_BUILD_DIR/build/ios-launch-diagnostics"
mkdir -p "$OUT"
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
unzip -q "$IPA_PATH" -d "$TEMP"
APP="$(find "$TEMP/Payload" -maxdepth 1 -type d -name '*.app' -print -quit)"
test -n "$APP"
test -f "$APP/Info.plist"
codesign --verify --deep --strict --verbose=2 "$APP" > "$OUT/ipa-signature.txt" 2>&1
codesign -dvv "$APP" >> "$OUT/ipa-signature.txt" 2>&1
codesign -d --entitlements :- "$APP" > "$TEMP/entitlements.plist" 2>/dev/null
test -s "$TEMP/entitlements.plist"
test -f "$APP/embedded.mobileprovision"
security cms -D -i "$APP/embedded.mobileprovision" > "$TEMP/profile.plist"
python3 - "$APP" "$TEMP/entitlements.plist" "$TEMP/profile.plist" "$OUT" <<'PY'
import sys,pathlib,plistlib,hashlib,json,datetime
app=pathlib.Path(sys.argv[1]); ent=plistlib.load(open(sys.argv[2],"rb")); profile=plistlib.load(open(sys.argv[3],"rb")); out=pathlib.Path(sys.argv[4])
info=plistlib.load(open(app/'Info.plist','rb'))
assert info['CFBundleIdentifier']=='com.sergiocollicelli.glorypad'
assert info['CFBundleShortVersionString']=='1.1' and info['CFBundleVersion']=='5'
assert 'audio' in info['UIBackgroundModes']
assert not ent.get('get-task-allow',False) and not profile['Entitlements'].get('get-task-allow',False)
assert not profile.get('ProvisionedDevices') and not profile.get('ProvisionsAllDevices',False)
exp=profile['ExpirationDate']; now=datetime.datetime.now(datetime.timezone.utc)
if exp.tzinfo is None: exp=exp.replace(tzinfo=datetime.timezone.utc)
assert exp > now
team=ent['com.apple.developer.team-identifier']
assert team in profile['TeamIdentifier']
assert ent['application-identifier']==f'{team}.com.sergiocollicelli.glorypad'
assert profile['Entitlements']['application-identifier']==ent['application-identifier']
assert 'Authority=Apple Distribution:' in (out/'ipa-signature.txt').read_text()
def digest(p): return hashlib.sha256(p.read_bytes()).hexdigest()
banks=['pads-foundations','pads-organic','pads-studio','pads-warm']
verified={}
for bank in banks:
    src=pathlib.Path('www/assets')/bank; dst=app/'public/assets'/bank
    source={p.name:digest(p) for p in src.glob('*.m4a')}
    target={p.name:digest(p) for p in dst.glob('*.m4a')}
    assert len(source)==12 and source==target, f'Pad assets differ in signed IPA: {bank}'
    verified[bank]=len(target)
assert sum(verified.values())==48
gate=json.load(open(out/'offline-audio-qa.json'))
assert gate['passed'] is True and len(gate['checks'])==16 and all(gate['checks'].values())
assert gate['measurements']['all48Count']==48
report=dict(bundle=info['CFBundleIdentifier'],version=info['CFBundleShortVersionString'],build=info['CFBundleVersion'],backgroundAudio=True,appleDistributionSignature=True,developmentEntitlement=False,deviceSpecificProvision=False,profileExpiry=exp.isoformat(),matchingPadAssets=verified,nativeOfflineChecks=16,appStoreSubmission=False,testFlightAssignment=False)
(out/'private-ipa-validation.json').write_text(json.dumps(report,indent=2))
print(json.dumps(report,indent=2))
PY
echo "PASS: signed App Store distribution IPA, version 1.1 build 5, background audio, all 48 packaged AAC hashes and 16 offline QA checks. Upload only; no automatic distribution or App Store submission."
