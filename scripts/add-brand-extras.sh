#!/bin/bash
# Adds the logo assets to a private theme made by import-brand.sh.
# Run it again after import-brand.sh, which rewrites theme.json without them.
set -euo pipefail

if [[ $# -ne 2 ]]; then
    printf 'Usage: %s private-theme-directory logo-image\n' "$0" >&2
    exit 64
fi
repo=$(cd "$(dirname "$0")/.." && pwd)
theme=$(cd "$1" && pwd)
logo=$2
assets="$theme/assets"
[[ -f "$theme/theme.json" && -f "$logo" ]] || { printf 'Theme or logo not found.\n' >&2; exit 66; }

tools=$(mktemp -d)
trap 'rm -rf "$tools"' EXIT
xcrun swiftc -O "$repo/scripts/logo-assets.swift" -o "$tools/logo"

# logo-mark.png (top bar) and logo-watermark.png (desktop logo).
"$tools/logo" "$logo" "$assets"
/usr/bin/python3 -I - "$theme/theme.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
extra = {"logo-mark": "assets/logo-mark.png", "logo-watermark": "assets/logo-watermark.png",
         "mascot-home": "assets/mascot-home.webp", "mascot-documents": "assets/mascot-documents.webp"}
manifest["assets"].update(extra)
open(path, "w").write(json.dumps(manifest, indent=2) + "\n")
PY
printf 'Logo assets added to %s\n' "$theme"
