#!/bin/bash
# Prints a read-only preflight inventory without user identities or serial numbers.

set -u
PATH='/usr/bin:/bin:/usr/sbin:/sbin'
LC_ALL=C
export PATH LC_ALL
user_applications_dir=${HOME:+$HOME/Applications}

if [[ $(uname -s) != Darwin ]]; then
    printf 'A-Worthy Desktop audit requires macOS. Run it on the target Mac.\n' >&2
    exit 1
fi

read_value() {
    local value
    if value=$("$@" 2>/dev/null) && [[ -n $value ]]; then
        printf '%s\n' "$value"
    else
        printf 'unknown\n'
    fi
}

print_field() {
    printf '%s: %s\n' "$1" "$2"
}

print_preference() {
    local label=$1 kind=$2 scope=$3 key=$4 value
    value=$(read_value defaults read "$scope" "$key")
    case "$kind:$value" in
        boolean:1) value=on ;;
        boolean:0) value=off ;;
        integer:*) [[ $value =~ ^[0-9]+$ ]] || value='unknown or unset' ;;
        orientation:left|orientation:bottom|orientation:right|appearance:Dark|appearance:Light) ;;
        *) value='unknown or unset' ;;
    esac
    print_field "$label" "$value"
}

has_app() {
    local name
    for name in "$@"; do
        if [[ -d /Applications/$name.app ]] ||
            [[ -n $user_applications_dir && -d $user_applications_dir/$name.app ]]; then
            return 0
        fi
    done
    return 1
}

report_app() {
    local label=$1
    shift
    if has_app "$@"; then
        printf '  %s\n' "$label"
    fi
}

report_tool() {
    if [[ -x /opt/homebrew/bin/$1 || -x /usr/local/bin/$1 ]]; then
        printf '  %s\n' "$1"
    fi
}

printf 'A-Worthy Desktop macOS preflight\n\n'
print_field 'macOS version' "$(read_value sw_vers -productVersion)"
print_field 'macOS build' "$(read_value sw_vers -buildVersion)"
print_field 'Mac model identifier' "$(read_value sysctl -n hw.model)"
print_field 'Chip' "$(read_value sysctl -n machdep.cpu.brand_string)"
print_field 'Memory in bytes' "$(read_value sysctl -n hw.memsize)"

process_arch=$(read_value uname -m)
arm64_support=$(read_value sysctl -n hw.optional.arm64)
translated=$(read_value sysctl -n sysctl.proc_translated)
case "$process_arch:$arm64_support:$translated" in
    arm64:*:*|*:1:*|*:*:1) hardware_arch=arm64 ;;
    x86_64:0:*|x86_64:unknown:0|x86_64:unknown:unknown) hardware_arch=x86_64 ;;
    *) hardware_arch=unknown ;;
esac
case "$hardware_arch:$process_arch:$translated" in
    *:*:1) rosetta=active ;;
    arm64:arm64:*|arm64:*:0) rosetta=inactive ;;
    x86_64:*:*) rosetta='not applicable' ;;
    *) rosetta=unknown ;;
esac
print_field 'Hardware architecture' "$hardware_arch"
print_field 'Audit process architecture' "$process_arch"
print_field 'Rosetta translation of audit process' "$rosetta"

# NSScreen supplies geometry without reading hardware serials or display names.
display_report=$(osascript -l JavaScript 2>/dev/null <<'JXA'
ObjC.import('AppKit');

function run() {
    var screens = $.NSScreen.screens;
    var count = Number(screens.count);
    if (!isFinite(count) || count < 1) {
        return 'Display count: unknown';
    }

    var lines = ['Display count: ' + count];
    for (var index = 0; index < count; index += 1) {
        var screen = screens.objectAtIndex(index);
        var size = screen.frame.size;
        var scale = Number(screen.backingScaleFactor);
        lines.push('Display ' + (index + 1) + ': ' + Math.round(size.width) +
            ' x ' + Math.round(size.height) + ' points, ' + scale + 'x scale');
    }
    return lines.join('\n');
}
JXA
)
printf '%s\n' "${display_report:-Display count: unknown}"

printf '\nSystem protections\n'
# Some macOS versions return a nonzero status when a protection is off.
sip_output=$(csrutil status 2>&1)
case $sip_output in
    *'Custom Configuration'*) sip_status='custom configuration' ;;
    *'status: enabled.'*) sip_status=enabled ;;
    *'status: disabled.'*) sip_status=disabled ;;
    *) sip_status=unknown ;;
esac
gatekeeper_output=$(spctl --status 2>&1)
case $gatekeeper_output in
    'assessments enabled') gatekeeper_status=enabled ;;
    'assessments disabled') gatekeeper_status=disabled ;;
    *) gatekeeper_status=unknown ;;
esac
print_field 'System Integrity Protection' "$sip_status"
print_field 'Gatekeeper assessments' "$gatekeeper_status"

printf '\nDeveloper tools\n'
if xcode-select -p >/dev/null 2>&1; then
    print_field 'Selected developer directory' available
else
    print_field 'Selected developer directory' unavailable
fi

for app in Xcode Xcode-beta; do
    for applications_dir in /Applications "$user_applications_dir"; do
        xcode_bundle="$applications_dir/$app.app"
        if [[ -n $applications_dir && -d $xcode_bundle ]]; then
            print_field "$app in a standard Applications location" \
                "$(read_value defaults read "$xcode_bundle/Contents/Info" CFBundleShortVersionString)"
        fi
    done
done

clt_version=$(pkgutil --pkg-info com.apple.pkg.CLTools_Executables 2>/dev/null |
    awk '$1 == "version:" && $2 ~ /^[0-9.]+$/ { print $2; exit }')
print_field 'Command Line Tools receipt version' "${clt_version:-unknown or absent}"

printf '\nStored appearance and Dock preferences\n'
print_preference 'Appearance' appearance -g AppleInterfaceStyle
print_preference 'Automatic appearance switching' boolean -g AppleInterfaceStyleSwitchesAutomatically
print_preference 'Menu bar auto-hide' boolean -g _HIHideMenuBar
print_preference 'Dock position' orientation com.apple.dock orientation
print_preference 'Dock size' integer com.apple.dock tilesize
print_preference 'Dock auto-hide' boolean com.apple.dock autohide
print_preference 'Dock magnification' boolean com.apple.dock magnification
print_preference 'Dock magnified size' integer com.apple.dock largesize
print_preference 'Dock recent apps' boolean com.apple.dock show-recents

printf '\nKnown customization software in standard locations\n'
software=$(
    report_app 'ActiveDock' ActiveDock ActiveDock2 'ActiveDock 2'
    report_app 'Alfred' Alfred 'Alfred 4' 'Alfred 5'
    report_app 'Bartender' Bartender 'Bartender 4' 'Bartender 5' 'Bartender 6'
    report_app 'BetterTouchTool' BetterTouchTool
    report_app 'cDock' cDock
    report_app 'DockDoor' DockDoor
    report_app 'DockMate' DockMate
    report_app 'Dozer' Dozer
    report_app 'Hammerspoon' Hammerspoon
    report_app 'Hidden Bar' 'Hidden Bar' Hidden
    report_app 'Ice' Ice
    report_app 'IconChamp' IconChamp
    report_app 'Karabiner-Elements' Karabiner-Elements
    report_app 'LiteIcon' LiteIcon
    report_app 'Plash' Plash
    report_app 'Raycast' Raycast
    report_app 'Replacicon' Replacicon
    report_app 'uBar' uBar
    report_app 'Übersicht' Übersicht Ubersicht
    report_app 'Vanilla' Vanilla
    report_app 'WidgetWall' WidgetWall
    report_tool dockutil
    report_tool skhd
    report_tool yabai
)
printf '%s\n' "${software:-  No curated matches found.}"
