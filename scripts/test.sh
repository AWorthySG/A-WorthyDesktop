#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo"
for script in scripts/*.sh tests/*.sh; do /bin/bash -n "$script"; done
/bin/bash tests/audit-macos-tests.sh
/bin/bash tests/install-app-tests.sh

/usr/bin/python3 -I -B tests/test_inbox_renewal.py
/usr/bin/python3 -I -B tests/test_inbox_service.py

developer=$(/usr/bin/xcode-select -p)
plugin="$developer/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$plugin" ]]; then
    swift test --disable-xctest -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
else
    swift test --disable-xctest "$@"
fi
