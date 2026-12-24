#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift Tools/PrepareArtwork.swift
if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fi
workdir=$(mktemp -d "${TMPDIR:-/tmp}/aw-inbox.XXXXXX")
trap 'rm -rf "$workdir"' EXIT
arch=$(uname -m)
flags=(-swift-version 5 -target "$arch-apple-macosx14.0" -parse-as-library)
verify_artwork() {
  local directory="$1" source
  local images=("$directory"/*.png)
  [[ ${#images[@]} -eq 9 ]] || { echo "Expected nine mascot PNGs in $directory"; exit 1; }
  for source in whatsapp telegram messages mail facebook instagram chatgpt claude rednote; do
    cmp "Inbox/Resources/Assets.xcassets/$source.imageset/$source@2x.png" "$directory/$source.png"
  done
  echo "PASS  All nine notification images match their source assets"
}
swiftc "${flags[@]}" Inbox/InboxCore.swift Tests/CoreTests.swift -o "$workdir/core"
"$workdir/core"
cp -R Inbox/Resources/NotificationArt "$workdir/"
verify_artwork "$workdir/NotificationArt"
swiftc "${flags[@]}" Inbox/{InboxCore,Health,CountSnapshot,Digest,Delivery}.swift Tests/DeliveryTests.swift -o "$workdir/delivery"
"$workdir/delivery"
swiftc "${flags[@]}" Inbox/{InboxCore,Health,CountSnapshot,Digest,Delivery,InboxModel}.swift Tests/ModelTests.swift -o "$workdir/model"
"$workdir/model"
swiftc "${flags[@]}" Inbox/{InboxCore,Health}.swift Tests/HealthTests.swift -o "$workdir/health"
"$workdir/health"
swiftc "${flags[@]}" Inbox/{InboxCore,Health,CountSnapshot,Digest,Delivery,InboxModel}.swift Tests/WorkflowTests.swift -o "$workdir/workflows"
"$workdir/workflows"
swiftc "${flags[@]}" Inbox/{InboxCore,Health,CountSnapshot,Digest,Delivery,InboxModel,BriefingView,InboxView}.swift Tests/UpgradeTests.swift -o "$workdir/upgrade"
"$workdir/upgrade"
swiftc "${flags[@]}" Inbox/{InboxCore,Health,CountSnapshot,Digest,Delivery}.swift Tests/ScheduleTests.swift -o "$workdir/schedule"
"$workdir/schedule"
Tests/check-device.sh
swiftc "${flags[@]}" Inbox/*.swift -o "$workdir/AWorthyInbox"
echo "PASS  SwiftUI sources compile and link on the Mac host"
plutil -lint InboxCounts.entitlements Inbox/Info.plist Widget/Info.plist 'A-Worthy Inbox.xcodeproj/project.pbxproj'
if xcrun --sdk iphoneos --show-sdk-path > /dev/null 2>&1; then
  xcodebuild -project 'A-Worthy Inbox.xcodeproj' -scheme 'A-Worthy Inbox' -configuration Debug \
      -destination 'generic/platform=iOS' -derivedDataPath "$workdir/ios" CODE_SIGNING_ALLOWED=NO build
  verify_artwork "$workdir/ios/Build/Products/Debug-iphoneos/AWorthyInbox.app/NotificationArt"
  verify_artwork "$workdir/ios/Build/Products/Debug-iphoneos/AWorthyInbox.app/PlugIns/AWorthyInboxWidget.appex/NotificationArt"
else
  echo "SKIP  The iOS build needs the iPhoneOS SDK from Xcode."
fi
