#!/bin/bash
# Free local install or reinstall. No downloads of third-party tools, credentials or message data.
set -euo pipefail
cd "$(dirname "$0")"
if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fi
if ! xcrun --find devicectl >/dev/null 2>&1 || ! xcrun -sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  echo "Finish installing Xcode with iOS support on this Mac, then open Xcode once."
  exit 1
fi
swift Tools/PrepareArtwork.swift
project='A-Worthy Inbox.xcodeproj'
scheme='A-Worthy Inbox'
temp=$(mktemp -d "${TMPDIR:-/tmp}/aw-install.XXXXXX")
trap 'rm -rf "$temp"' EXIT
derived="$HOME/Library/Developer/Xcode/DerivedData/AWorthyInboxAir"
xcrun devicectl list devices --json-output "$temp/devices.json" >/dev/null
udid=$(xcrun swift Tools/FindAir.swift "$temp/devices.json")
options=(-project "$project" -scheme "$scheme" -configuration Debug -destination "platform=iOS,id=$udid" -derivedDataPath "$derived")
# Use only the team selected for this project. A Personal Team can also be supplied at invocation.
team=${AW_PERSONAL_TEAM:-}
if [[ -z "$team" ]]; then
  xcodebuild "${options[@]}" -showBuildSettings > "$temp/settings"
  team=$(awk '/^Build settings for action .* target AWorthyInbox:/ {inapp=1; next} /^Build settings for action/ {inapp=0} inapp && $1=="DEVELOPMENT_TEAM" { print $3; exit }' "$temp/settings")
fi
if [[ ! "$team" =~ ^[[:alnum:]]{10}$ ]]; then
  echo "In Xcode choose your Personal Team under Signing & Capabilities for AWorthyInbox and AWorthyInboxWidget."
  exit 1
fi
echo "Building for iPhone Air with the selected Xcode team…"
xcodebuild "${options[@]}" -quiet -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$team" build
app="$derived/Build/Products/Debug-iphoneos/AWorthyInbox.app"
codesign --verify --deep --strict "$app"
bundle=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
[[ "$bundle" == sg.aworthy.inbox.air* ]] || { echo "Unexpected app identifier. Installation stopped."; exit 1; }
for target in "$app" "$app/PlugIns/AWorthyInboxWidget.appex"; do
    security cms -D -i "$target/embedded.mobileprovision" -o "$temp/profile.plist"
    expires=$(/usr/libexec/PlistBuddy -c 'Print ExpirationDate' "$temp/profile.plist")
    echo "Signing expiry for $(basename "$target") — $expires"
    rm -f "$temp/profile.plist"
done
xcrun devicectl device install app --device "$udid" "$app"
xcrun devicectl device process launch --device "$udid" "$bundle"
echo "Opened A-Worthy Inbox. Choose Set up and test, then Test one."
