#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
if [[ $# -gt 2 ]]; then
    printf 'Usage: %s [output.app] [private-theme-directory]\n' "$0" >&2
    exit 64
fi
output=${1:-"$repo/dist/A-Worthy Desktop.app"}
theme=${2:-"$repo/private-assets/theme"}
# Without an identity, use the local "A-Worthy Local Signing" certificate if this Mac has one, so
# permissions such as Accessibility survive rebuilds; ad-hoc signing makes every build a new app to macOS.
local_identity="A-Worthy Local Signing"
if [[ -z "${AWORTHY_SIGN_IDENTITY:-}" ]] && security find-identity -p codesigning 2>/dev/null | grep -q "\"$local_identity\""; then
    identity=$local_identity
else
    identity=${AWORTHY_SIGN_IDENTITY:--}
fi
group=${AWORTHY_APP_GROUP:-}

if [[ -e "$output" || "$output" != *.app ]]; then
    printf 'Choose a new output path ending in .app.\n' >&2
    exit 64
fi
if [[ -n "$group" && "$identity" == "-" ]]; then
    printf 'Widget theme sharing requires a signing identity with the App Group entitlement.\n' >&2
    exit 64
fi
if [[ -n "$group" && ! "$group" =~ ^[A-Za-z0-9.-]+$ ]]; then
    printf 'The App Group identifier contains unexpected characters.\n' >&2
    exit 64
fi
if [[ "$group" == group.* && ( ! -f "${AWORTHY_HOST_PROFILE:-}" || ! -f "${AWORTHY_WIDGET_PROFILE:-}" ) ]]; then
    printf 'Supply provisioning profiles for both bundles for a group.-prefixed App Group.\n' >&2
    exit 64
fi

mkdir -p "$(dirname "$output")"
output="$(cd "$(dirname "$output")" && pwd)/$(basename "$output")"
staging=$(mktemp -d "$(dirname "$output")/.aworthy-package.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT
app="$staging/A-Worthy Desktop.app"
ext="$app/Contents/PlugIns/A-Worthy Theme.appex"

cd "$repo"
swift build -c release --product AWorthyDesktop >&2
swift build -c release --product AWorthyWidget >&2
bin=$(swift build -c release --show-bin-path)

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$ext/Contents/MacOS" "$ext/Contents/Resources"
install -m 755 "$bin/AWorthyDesktop" "$app/Contents/MacOS/AWorthyDesktop"
install -m 755 "$bin/AWorthyWidget" "$ext/Contents/MacOS/AWorthyWidget"
install -m 644 Packaging/inbox_renewal.py "$app/Contents/Resources/inbox_renewal.py"
install -m 644 Packaging/inbox_service.py "$app/Contents/Resources/inbox_service.py"
cp Packaging/App-Info.plist "$app/Contents/Info.plist"
cp Packaging/Widget-Info.plist "$ext/Contents/Info.plist"
# Shown on the Set up page. "-edited" marks a build made with uncommitted changes.
if commit=$(git rev-parse --short HEAD 2>/dev/null); then
    git diff --quiet HEAD -- || commit="$commit-edited"
    plutil -insert AWorthyCommit -string "$commit" "$app/Contents/Info.plist"
fi
for destination in "$app" "$ext"; do
    cp Assets/Nunito/Nunito.ttf Assets/Nunito/OFL.txt "$destination/Contents/Resources/"
done

if [[ -f "$theme/theme.json" ]]; then
    /usr/bin/ditto "$theme" "$app/Contents/Resources/Theme"
    # Keep full-resolution originals in the private pack. Ship only Retina-sized
    # copies in the signed app. Optional stickers can be absent in public builds.
    dock="$app/Contents/Resources/Theme/assets/dock"
    if [[ -d "$dock" && ! -L "$dock" ]]; then
        for png in "$dock"/*.png; do
            [[ -f "$png" && ! -L "$png" ]] || continue
            if /usr/bin/sips -Z 320 "$png" --out "$staging/dock-tile.png" >/dev/null; then
                mv "$staging/dock-tile.png" "$png"
            fi
        done
    fi
    if [[ -f "$theme/assets/launcher-icon.png" ]]; then
        cp "$theme/assets/launcher-icon.png" "$ext/Contents/Resources/Mascot.png"
    fi
    if [[ -f "$theme/app-icon.png" ]]; then
        iconset="$staging/AppIcon.iconset"
        mkdir "$iconset"
        for size in 16 32 128 256 512; do
            /usr/bin/sips -z "$size" "$size" "$theme/app-icon.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
            /usr/bin/sips -z "$((size * 2))" "$((size * 2))" "$theme/app-icon.png" \
                --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
        done
        /usr/bin/iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
        /usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string AppIcon' "$app/Contents/Info.plist"
    fi
fi

widget_entitlements="$staging/widget.plist"
host_entitlements="$staging/host.plist"
plutil -create xml1 "$widget_entitlements"
/usr/libexec/PlistBuddy -c 'Add :com.apple.security.app-sandbox bool true' "$widget_entitlements"
host_options=()
if [[ "$identity" != "-" ]]; then
    # The hardened runtime blocks EventKit unless the host declares calendar access.
    plutil -create xml1 "$host_entitlements"
    /usr/libexec/PlistBuddy -c 'Add :com.apple.security.personal-information.calendars bool true' "$host_entitlements"
    # ...and Apple Events, which list Safari's and Chrome's windows on every desktop.
    /usr/libexec/PlistBuddy -c 'Add :com.apple.security.automation.apple-events bool true' "$host_entitlements"
    host_options=(--entitlements "$host_entitlements")
fi
if [[ -n "$group" ]]; then
    [[ -f "$host_entitlements" ]] || plutil -create xml1 "$host_entitlements"
    for entitlements in "$host_entitlements" "$widget_entitlements"; do
        /usr/libexec/PlistBuddy -c 'Add :com.apple.security.application-groups array' "$entitlements"
        /usr/libexec/PlistBuddy -c "Add :com.apple.security.application-groups:0 string $group" "$entitlements"
    done
    for destination in "$app" "$ext"; do
        plutil -insert AWorthyAppGroup -string "$group" "$destination/Contents/Info.plist"
    done
    host_options=(--entitlements "$host_entitlements")
fi
if [[ -n "${AWORTHY_HOST_PROFILE:-}" ]]; then
    cp "$AWORTHY_HOST_PROFILE" "$app/Contents/embedded.provisionprofile"
fi
if [[ -n "${AWORTHY_WIDGET_PROFILE:-}" ]]; then
    cp "$AWORTHY_WIDGET_PROFILE" "$ext/Contents/embedded.provisionprofile"
fi

signing_options=(--timestamp=none)
if [[ "$identity" == "$local_identity" ]]; then
    signing_options=(--timestamp=none --options runtime)   # a local certificate gets no secure timestamp
elif [[ "$identity" != "-" ]]; then
    signing_options=(--timestamp --options runtime)
fi
plutil -lint -- "$app/Contents/Info.plist" "$ext/Contents/Info.plist" >&2
codesign --force --sign "$identity" "${signing_options[@]}" --entitlements "$widget_entitlements" "$ext"
codesign --force --sign "$identity" "${signing_options[@]}" ${host_options[@]+"${host_options[@]}"} "$app"
codesign --verify --deep --strict "$app"
mv -n "$app" "$output"
test ! -e "$app"
printf '%s\n' "$output"
