#!/bin/bash

set -eu
repo_dir=$(cd "$(dirname "$0")/.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/aworthy-audit.XXXXXXXX")
trap 'rm -rf "$test_dir"' EXIT

mkdir -p "$test_dir/bin" "$test_dir/Applications/Raycast.app"
# Keep the real audit bound to system binaries. Give only this test copy the fixtures.
sed -e 's|^PATH=.*|PATH="$AWORTHY_AUDIT_TEST_BIN:$PATH"|' \
    -e 's|^user_applications_dir=.*|user_applications_dir="$AWORTHY_AUDIT_TEST_APPS"|' \
    "$repo_dir/scripts/audit-macos.sh" > "$test_dir/audit-macos.sh"

cat > "$test_dir/bin/fixture" <<'FIXTURE'
#!/bin/bash
case "${0##*/}:$*" in
    'uname:-s') printf '%s\n' "$AUDIT_TEST_HOST" ;;
    'uname:-m') printf 'x86_64\n' ;;
    'sw_vers:-productVersion') printf '26.1\n' ;;
    'sw_vers:-buildVersion') printf '25B78\n' ;;
    'sysctl:-n hw.model') printf 'Mac16,1\n' ;;
    'sysctl:-n machdep.cpu.brand_string') printf 'Apple M4\n' ;;
    'sysctl:-n hw.memsize') printf '17179869184\n' ;;
    'sysctl:-n hw.optional.arm64') printf '1\n' ;;
    'sysctl:-n sysctl.proc_translated') printf '1\n' ;;
    'osascript:-l JavaScript') exit 1 ;;
    'csrutil:status') printf 'System Integrity Protection status: enabled.\n' ;;
    'spctl:--status') printf 'assessments disabled\n' >&2; exit 1 ;;
    'xcode-select:-p') printf '/Users/DO_NOT_REPORT/Xcode.app/Contents/Developer\n' ;;
    'pkgutil:--pkg-info com.apple.pkg.CLTools_Executables')
        printf 'version: 26.1\nlocation: DO_NOT_REPORT\n' ;;
    'defaults:read -g AppleInterfaceStyle') printf 'Dark\n' ;;
    'defaults:read com.apple.dock orientation') printf 'DO_NOT_REPORT\n' ;;
    'defaults:read com.apple.dock tilesize') printf '48\n' ;;
    'defaults:read com.apple.dock autohide') printf '1\n' ;;
    *) exit 1 ;;
esac
FIXTURE
chmod +x "$test_dir/bin/fixture"
for command in uname sw_vers sysctl osascript csrutil spctl xcode-select pkgutil defaults; do
    ln -s fixture "$test_dir/bin/$command"
done

export AWORTHY_AUDIT_TEST_BIN="$test_dir/bin"
export AWORTHY_AUDIT_TEST_APPS="$test_dir/Applications"

if AUDIT_TEST_HOST=Linux /bin/bash "$test_dir/audit-macos.sh" \
    > "$test_dir/stdout" 2> "$test_dir/stderr"; then
    printf 'Expected the audit to fail outside macOS.\n' >&2
    exit 1
fi
[[ ! -s $test_dir/stdout ]]
grep -Fq 'requires macOS' "$test_dir/stderr"

report=$(AUDIT_TEST_HOST=Darwin /bin/bash "$test_dir/audit-macos.sh")
for expected in \
    'macOS version: 26.1' \
    'macOS build: 25B78' \
    'Mac model identifier: Mac16,1' \
    'Hardware architecture: arm64' \
    'Audit process architecture: x86_64' \
    'Rosetta translation of audit process: active' \
    'Display count: unknown' \
    'System Integrity Protection: enabled' \
    'Gatekeeper assessments: disabled' \
    'Command Line Tools receipt version: 26.1' \
    'Appearance: Dark' \
    'Dock position: unknown or unset' \
    'Dock size: 48' \
    'Dock auto-hide: on' \
    '  Raycast'; do
    if ! grep -Fxq "$expected" <<< "$report"; then
        printf 'Audit report is missing "%s".\n' "$expected" >&2
        exit 1
    fi
done

if grep -Fq 'DO_NOT_REPORT' <<< "$report"; then
    printf 'Audit report contains a value that should be private.\n' >&2
    exit 1
fi

printf 'macOS audit tests passed.\n'
