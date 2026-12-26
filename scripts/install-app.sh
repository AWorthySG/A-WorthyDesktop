#!/bin/bash
# Builds A-Worthy Desktop, keeps the installed copy as a backup and installs the new one.
# It never quits or opens the app, and never deletes a copy.
set -euo pipefail

usage() {
    cat <<'USAGE'
Usage: scripts/install-app.sh [--app built.app] [--retire old.app]

  --app     Install this packaged app instead of building one.
  --retire  Also move an old copy kept somewhere else into the backups folder.

Set AWORTHY_INSTALL_DIR or AWORTHY_BACKUP_DIR to use other folders.
USAGE
}

fail() { printf '%s\n' "$1" >&2; exit "${2:-1}"; }

repo=$(cd "$(dirname "$0")/.." && pwd)
name="A-Worthy Desktop"
identifier="sg.aworthy.desktop"
install_dir=${AWORTHY_INSTALL_DIR:-/Applications}
backup_dir=${AWORTHY_BACKUP_DIR:-"$HOME/Library/Application Support/A-Worthy Desktop Backups"}
source_app=""
retire=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app | --retire)
            [[ $# -ge 2 && -n "$2" ]] || { usage >&2; exit 64; }
            if [[ "$1" == --app ]]; then source_app=${2%/}; else retire=${2%/}; fi
            shift 2 ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; exit 64 ;;
    esac
done

read_key() { plutil -extract "$2" raw -o - "$1/Contents/Info.plist" 2>/dev/null; }

require_ours() {
    [[ -d "$1" && ! -L "$1" ]] || fail "No app at: $1"
    [[ "$(read_key "$1" CFBundleIdentifier || true)" == "$identifier" ]] || fail "This is not A-Worthy Desktop: $1"
}

require_quit() {
    if pgrep -x AWorthyDesktop >/dev/null; then
        fail "A-Worthy Desktop is running. Quit it with Command-Q, then run this script again. Nothing was changed."
    fi
}

# A login LaunchAgent can reference the earlier bundle directly, even if
# Desktop's own login-item switch is off. Never strand it or rewrite it silently.
require_safe_retirement() {
    local plist="$HOME/Library/LaunchAgents/sg.aworthy.desktop.login.plist" arg i=0
    [[ -n "$retire" && -f "$plist" ]] || return 0
    /usr/bin/plutil -lint -- "$plist" >/dev/null || fail "Cannot verify the A-Worthy login item."
    while arg=$(/usr/bin/plutil -extract "ProgramArguments.$i" raw -o - "$plist" 2>/dev/null); do
        if [[ "$arg" -ef "$retire" || "$arg" -ef "$retire/Contents/MacOS/AWorthyDesktop" ]]; then
            fail "The login item opens $retire. Update that copy in place with AWORTHY_INSTALL_DIR set to its parent folder and omit --retire, or migrate the login item first."
        fi
        i=$((i+1))
    done
}

# Replacing a paired installation with the older Set up build would silently
# remove the launcher indicator and the background worker update path.
require_renewal_resources() {
    local candidate="$1" helper
    if [[ -f "$HOME/Library/Application Support/A-Worthy Desktop/InboxRenewal/config.json" ||
          -f "$target/Contents/Resources/inbox_service.py" ||
          ( -n "$retire" && -f "$retire/Contents/Resources/inbox_service.py" ) ]]; then
        for helper in inbox_service.py inbox_renewal.py; do
            [[ -s "$candidate/Contents/Resources/$helper" ]] ||
                fail "This build is missing $helper. Choose the combined A-Worthy Desktop build to preserve Inbox renewal."
        done
    fi
}

# The backup loses its .app ending, so macOS cannot open it in place of the installed copy.
back_up() {
    local label base number=1
    label="$(read_key "$1" CFBundleShortVersionString || printf 'unknown') ($(read_key "$1" CFBundleVersion || printf '?'))"
    base="$backup_dir/$name $label $(date '+%Y-%m-%d %H%M%S')"
    backup="$base.backup"
    while [[ -e "$backup" ]]; do
        number=$((number + 1))
        backup="$base $number.backup"
    done
    mv "$1" "$backup"
}

target="$install_dir/$name.app"
require_quit
[[ -d "$install_dir" && -w "$install_dir" ]] || fail "Cannot write to $install_dir. Use an administrator account or set AWORTHY_INSTALL_DIR."
if [[ -e "$target" || -L "$target" ]]; then require_ours "$target"; fi
if [[ -n "$retire" ]]; then
    require_ours "$retire"
    [[ ! "$retire" -ef "$target" ]] || fail "--retire names the installed copy, which is backed up already."
fi

require_safe_retirement

work=$(mktemp -d "${TMPDIR:-/tmp}/aworthy-install.XXXXXXXX")
staging=$(mktemp -d "$install_dir/.aworthy-install.XXXXXXXX")
trap 'rm -rf "$work" "$staging"' EXIT

if [[ -z "$source_app" ]]; then
    source_app="$work/$name.app"
    "$repo/scripts/package-app.sh" "$source_app" >&2
fi
require_ours "$source_app"
if [[ -n "$retire" && "$retire" -ef "$source_app" ]]; then fail "--app and --retire name the same copy."; fi

staged="$staging/$name.app"
/usr/bin/ditto "$source_app" "$staged"
codesign --verify --deep --strict "$staged"
require_renewal_resources "$staged"
"$staged/Contents/MacOS/AWorthyDesktop" --smoke-test "$work/smoke-test" >&2

# The build takes minutes, so check again before anything moves.
require_quit
require_safe_retirement
mkdir -p "$backup_dir"
backup=""
if [[ -e "$target" ]]; then back_up "$target"; fi
if ! mv "$staged" "$target"; then
    if [[ -n "$backup" ]]; then mv "$backup" "$target"; fi
    fail "The new copy could not be installed. The earlier copy is still in place."
fi

printf 'Installed %s (%s): %s\n' "$(read_key "$target" CFBundleShortVersionString)" \
    "$(read_key "$target" CFBundleVersion)" "$target"
if [[ -n "$backup" ]]; then printf 'Earlier copy kept: %s\n' "$backup"; fi
if [[ -n "$retire" ]]; then
    back_up "$retire"
    printf 'Old copy moved to: %s\n' "$backup"
fi
printf 'To go back, quit the app, move the installed copy away and rename the backup to "%s".\n' "$target"
