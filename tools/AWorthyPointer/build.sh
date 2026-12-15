#!/bin/bash
# Build only. This does not install the app or register a cursor.
set -euo pipefail
base="$(cd "$(dirname "$0")" && pwd)"
resources=${1:-$base/Resources}
output=${2:-$base/../../dist/A-Worthy Pointer.app}
if [[ "$output" != *.app || -e "$output" || -L "$output" ]]; then
    echo "Choose a new output path ending in .app." >&2
    exit 64
fi
logo="$resources/logo-mark.png"
if [[ ! -f "$logo" ]]; then logo="$resources/assets/logo-mark.png"; fi
if [[ ! -f "$logo" || ! -f "$resources/gold-nib-cursor.png" ]]; then
    echo "Supply a private theme with logo-mark.png and gold-nib-cursor.png." >&2
    exit 66
fi

mkdir -p "$(dirname "$output")"
stage=$(mktemp -d "$(dirname "$output")/.pointer-build.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
candidate="$stage/A-Worthy Pointer.app"
contents="$candidate/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$base/Info.plist" "$contents/"
cp "$logo" "$resources/gold-nib-cursor.png" "$contents/Resources/"
if [[ -f "$resources/GoldNib.icns" ]]; then
    cp "$resources/GoldNib.icns" "$contents/Resources/"
else
    plutil -remove CFBundleIconFile "$contents/Info.plist"
fi
swiftc "$base/Registry.swift" "$base/EducationCursor.swift" "$base/CheckLogo.swift" -o "$stage/check-logo"
"$stage/check-logo" "$logo"
swiftc -O "$base/Registry.swift" "$base/EducationCursor.swift" "$base/Nib.swift" -o "$contents/MacOS/AWorthyPointer"
codesign --force --sign "${AWORTHY_SIGN_IDENTITY:-A-Worthy Local Signing}" --options runtime --timestamp=none "$candidate"
codesign --verify --strict --deep "$candidate"
mv "$candidate" "$output"
echo "$output"
