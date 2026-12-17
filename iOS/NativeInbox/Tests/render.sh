#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift Tools/PrepareArtwork.swift
tmp=$(mktemp -d "${TMPDIR:-/tmp}/aw-snapshot.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Preview.app/Contents"
mkdir -p "$app/Resources" "$app/MacOS" Previews
cp Inbox/Resources/Nunito.ttf Inbox/Resources/Assets.xcassets/*.imageset/*.png "$app/Resources/"
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx14.0" Inbox/{InboxCore,Health,CountSnapshot,Digest,Delivery,InboxView,InboxModel}.swift Tests/Render.swift -o "$app/MacOS/Preview"
cd Previews
"$app/MacOS/Preview"
