#!/bin/bash
# Runs scripts/install-app.sh on fixture apps in a temporary folder. Never touches /Applications.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
root=$(mktemp -d "${TMPDIR:-/tmp}/aworthy-install-tests.XXXXXXXX")
trap 'rm -rf "$root"' EXIT

export HOME="$root/home"
mkdir -p "$root/bin" "$root/install" "$HOME/Library/LaunchAgents"
# pgrep is replaced so a real running copy does not affect the test. codesign cannot sign fixtures.
printf '#!/bin/bash\n[[ -e "%s/running" ]]\n' "$root" > "$root/bin/pgrep"
printf '#!/bin/bash\n[[ ! -e "%s/bad-signature" ]]\n' "$root" > "$root/bin/codesign"
chmod +x "$root/bin/pgrep" "$root/bin/codesign"
export PATH="$root/bin:$PATH"
export AWORTHY_INSTALL_DIR="$root/install" AWORTHY_BACKUP_DIR="$root/backups"

die() { printf 'install-app test failed: %s\n' "$1" >&2; exit 1; }

make_app() { # path version build identifier
    mkdir -p "$1/Contents/MacOS"
    plutil -create xml1 "$1/Contents/Info.plist"
    plutil -insert CFBundleIdentifier -string "$4" "$1/Contents/Info.plist"
    plutil -insert CFBundleShortVersionString -string "$2" "$1/Contents/Info.plist"
    plutil -insert CFBundleVersion -string "$3" "$1/Contents/Info.plist"
    printf '#!/bin/bash\n[[ "$1" == --smoke-test && ! -e "%s/bad-smoke" ]]\n' "$root" > "$1/Contents/MacOS/AWorthyDesktop"
    chmod +x "$1/Contents/MacOS/AWorthyDesktop"
}

install_app() { /bin/bash "$repo/scripts/install-app.sh" "$@" > "$root/output" 2>&1; }
version() { plutil -extract CFBundleShortVersionString raw -o - "$1/Contents/Info.plist"; }
backups() { find "$root/backups" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l | tr -d ' '; }
target="$root/install/A-Worthy Desktop.app"

make_app "$root/v2.app" 0.2.0 13 sg.aworthy.desktop
make_app "$root/v3.app" 0.3.0 14 sg.aworthy.desktop
make_app "$root/old.app" 0.1.0 1 sg.aworthy.desktop
make_app "$root/other.app" 9.0 9 com.example.other

install_app --app "$root/v2.app" || die "first install"
[[ "$(version "$target")" == 0.2.0 && "$(backups)" == 0 ]] || die "first install result"

touch "$root/running"
if install_app --app "$root/v3.app"; then die "installed over a running app"; fi
rm "$root/running"
touch "$root/bad-smoke"
if install_app --app "$root/v3.app"; then die "installed an app that fails its smoke test"; fi
rm "$root/bad-smoke"
touch "$root/bad-signature"
if install_app --app "$root/v3.app"; then die "installed an app with a bad signature"; fi
rm "$root/bad-signature"
if install_app --app "$root/other.app"; then die "installed another app"; fi
if install_app --app "$root/v3.app" --retire "$root/other.app"; then die "retired another app"; fi
if install_app --app "$root/v3.app" --retire "$target"; then die "retired the installed copy"; fi
[[ "$(version "$target")" == 0.2.0 && "$(backups)" == 0 ]] || die "a refused install changed something"

# Test the owner's login path shape using only disposable files.
login="$HOME/Library/LaunchAgents/sg.aworthy.desktop.login.plist"
plutil -create xml1 "$login"
plutil -insert ProgramArguments -array "$login"
plutil -insert ProgramArguments.0 -string /usr/bin/open "$login"
plutil -insert ProgramArguments.1 -string "-g" "$login"
plutil -insert ProgramArguments.2 -string "$root/old.app" "$login"
if install_app --app "$root/v3.app" --retire "$root/old.app"; then die "retired the login app"; fi
grep -q 'login item opens' "$root/output" || die "login explanation"
[[ -d "$root/old.app" && "$(version "$target")" == 0.2.0 && "$(backups)" == 0 ]] || die "login guard moved files"
plutil -remove ProgramArguments.2 "$login"
plutil -insert ProgramArguments.2 -string "$target" "$login"
cp "$login" "$root/original.plist"

pairing="$HOME/Library/Application Support/A-Worthy Desktop/InboxRenewal"
mkdir -p "$pairing" "$root/v3.app/Contents/Resources"
echo '{}' > "$pairing/config.json"
echo 'test' > "$root/v3.app/Contents/Resources/inbox_renewal.py"
if install_app --app "$root/v3.app"; then die "dropped background service"; fi
grep -q 'missing inbox_service.py' "$root/output" || die "renewal explanation"
[[ "$(version "$target")" == 0.2.0 && "$(backups)" == 0 ]] || die "renewal guard moved files"
echo 'test' > "$root/v3.app/Contents/Resources/inbox_service.py"
install_app --app "$root/v3.app" --retire "$root/old.app" || die "update"
cmp "$login" "$root/original.plist" || die "in-place update changed login item"
[[ -s "$target/Contents/Resources/inbox_service.py" ]] || die "missing installed worker"
[[ "$(version "$target")" == 0.3.0 && "$(backups)" == 2 && ! -e "$root/old.app" && -d "$root/v3.app" ]] || die "update result"
kept=$(find "$root/backups" -maxdepth 1 -name 'A-Worthy Desktop 0.2.0 (13) *.backup')
[[ -n "$kept" && "$(version "$kept")" == 0.2.0 ]] || die "backup of the earlier copy"

mkdir "$root/other-install"
mkdir "$root/other-install/A-Worthy Desktop.app"
if AWORTHY_INSTALL_DIR="$root/other-install" install_app --app "$root/v3.app"; then die "replaced an unknown app"; fi
[[ -z "$(find "$root/install" -name '.aworthy-install.*')" ]] || die "staging folder left behind"

printf 'install-app tests passed.\n'
