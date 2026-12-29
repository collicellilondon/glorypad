#!/bin/sh
set -eu

APP_NAME="${APP_NAME:-GloryPad}"
BUNDLE_ID="${BUNDLE_ID:-com.sergiocollicelli.glorypad}"
MARKETING_VERSION="${MARKETING_VERSION:-1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
DEPLOYMENT_TARGET="${IOS_DEPLOYMENT_TARGET:-15.0}"

IOS_DIR="ios/App"
INFO_PLIST="$IOS_DIR/App/Info.plist"
PBXPROJ="$IOS_DIR/App.xcodeproj/project.pbxproj"
PODFILE="$IOS_DIR/Podfile"

if [ ! -d "$IOS_DIR" ]; then
  echo "Missing $IOS_DIR. Run npx cap add ios before this script."
  exit 1
fi

if [ ! -f "$INFO_PLIST" ]; then
  echo "Missing $INFO_PLIST."
  exit 1
fi

set_plist_value() {
  key="$1"
  type="$2"
  value="$3"

  if /usr/libexec/PlistBuddy -c "Set :$key $value" "$INFO_PLIST" 2>/dev/null; then
    return 0
  fi

  /usr/libexec/PlistBuddy -c "Add :$key $type $value" "$INFO_PLIST"
}

set_plist_value "CFBundleDisplayName" "string" "$APP_NAME"
set_plist_value "CFBundleName" "string" "$APP_NAME"
set_plist_value "CFBundleShortVersionString" "string" "$MARKETING_VERSION"
set_plist_value "CFBundleVersion" "string" "$BUILD_NUMBER"
set_plist_value "ITSAppUsesNonExemptEncryption" "bool" "false"
set_plist_value "NSMicrophoneUsageDescription" "string" "O GloryPad utiliza o microfone para detectar a afinacao do seu instrumento."
# Enable legitimate continuous worship audio while screen is locked.
if ! /usr/libexec/PlistBuddy -c "Print :UIBackgroundModes" "$INFO_PLIST" >/dev/null 2>&1; then
  /usr/libexec/PlistBuddy -c "Add :UIBackgroundModes array" "$INFO_PLIST"
fi
if ! /usr/libexec/PlistBuddy -c "Print :UIBackgroundModes" "$INFO_PLIST" | grep -Eq '^[[:space:]]*audio[[:space:]]*$'; then
  /usr/libexec/PlistBuddy -c "Add :UIBackgroundModes:0 string audio" "$INFO_PLIST"
fi


# Capacitor 8.5's SceneDelegate owns window creation; avoid a second storyboard window.
SCENE_DELEGATE="$IOS_DIR/App/SceneDelegate.swift"
if [ ! -f "$SCENE_DELEGATE" ] || ! grep -q 'configurationForConnecting' "$IOS_DIR/App/AppDelegate.swift" || ! grep -q 'SceneDelegate.swift in Sources' "$PBXPROJ"; then
  echo "iOS 27 requires a registered scene lifecycle; refusing to package an incompatible app."
  exit 1
fi
/usr/libexec/PlistBuddy -c "Delete :UIApplicationSceneManifest:UISceneConfigurations:UIWindowSceneSessionRoleApplication:0:UISceneStoryboardFile" "$INFO_PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Delete :UIMainStoryboardFile" "$INFO_PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Print :UIApplicationSceneManifest:UISceneConfigurations:UIWindowSceneSessionRoleApplication:0:UISceneDelegateClassName" "$INFO_PLIST"
plutil -lint "$INFO_PLIST"

if [ -f "$PBXPROJ" ]; then
  export BUNDLE_ID MARKETING_VERSION BUILD_NUMBER DEPLOYMENT_TARGET
  ruby -0pi -e '
    gsub(/PRODUCT_BUNDLE_IDENTIFIER = [^;]+;/, "PRODUCT_BUNDLE_IDENTIFIER = #{ENV["BUNDLE_ID"]};")
    gsub(/MARKETING_VERSION = [^;]+;/, "MARKETING_VERSION = #{ENV["MARKETING_VERSION"]};")
    gsub(/CURRENT_PROJECT_VERSION = [^;]+;/, "CURRENT_PROJECT_VERSION = #{ENV["BUILD_NUMBER"]};")
    gsub(/IPHONEOS_DEPLOYMENT_TARGET = [^;]+;/, "IPHONEOS_DEPLOYMENT_TARGET = #{ENV["DEPLOYMENT_TARGET"]};")
  ' "$PBXPROJ"
fi

if [ -f "$PODFILE" ]; then
  export DEPLOYMENT_TARGET
  if grep -q "^platform :ios" "$PODFILE"; then
    ruby -0pi -e 'gsub(/^platform :ios, .*/, "platform :ios, '\''#{ENV["DEPLOYMENT_TARGET"]}'\''")' "$PODFILE"
  else
    tmpfile="$PODFILE.tmp"
    printf "platform :ios, '%s'\n" "$DEPLOYMENT_TARGET" > "$tmpfile"
    cat "$PODFILE" >> "$tmpfile"
    mv "$tmpfile" "$PODFILE"
  fi
fi

# Register the app-local AVAudioPlayer bridge in the generated Capacitor 8.5 scene.
# SceneDelegate.swift already belongs to the Xcode target; this avoids brittle
# project.pbxproj edits and runs after cap sync when the platform is generated.
NATIVE_AUDIO_SOURCE="native/GloryPadAudio.swift"
if [ ! -f "$NATIVE_AUDIO_SOURCE" ]; then
  echo "Missing native audio bridge: $NATIVE_AUDIO_SOURCE"
  exit 1
fi
ruby - "$SCENE_DELEGATE" "$NATIVE_AUDIO_SOURCE" <<'RUBY'
scene, plugin = ARGV
source = File.read(scene)
marker = "// BEGIN GLORYPAD_NATIVE_AUDIO"
source = source.split(marker, 2).first
if source.include?("window?.rootViewController = CAPBridgeViewController()")
  source = source.sub("window?.rootViewController = CAPBridgeViewController()", "window?.rootViewController = gloryPadRootViewController()")
elsif source.include?("window?.rootViewController = GloryPadBridgeViewController()")
  source = source.sub("window?.rootViewController = GloryPadBridgeViewController()", "window?.rootViewController = gloryPadRootViewController()")
elsif !source.include?("window?.rootViewController = gloryPadRootViewController()")
  abort "Unexpected generated Capacitor SceneDelegate; cannot install audio plugin"
end
File.write(scene, source.rstrip + "\n\n" + marker + "\n" + File.read(plugin))
RUBY

echo "Configured $APP_NAME iOS metadata for $BUNDLE_ID, version $MARKETING_VERSION ($BUILD_NUMBER), iOS $DEPLOYMENT_TARGET."

