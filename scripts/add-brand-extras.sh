#!/bin/bash
# Adds the logo and mascot icon assets to a private theme made by import-brand.sh.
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
xcrun swiftc -O "$repo/scripts/mascot-icon.swift" -o "$tools/icon"

# logo-mark.png (top bar) and logo-watermark.png (desktop logo).
"$tools/logo" "$logo" "$assets"
# Mascot icons: source, output, share of the bottom cropped away (caption), share of the top cropped away.
"$tools/icon" "$assets/sticker-celebrate.jpg" "$assets/icon-themes.png" 0.30
"$tools/icon" "$assets/mascot-home.webp" "$assets/icon-desktop.png" 0
"$tools/icon" "$assets/sticker-wave.jpg" "$assets/icon-launcher.png" 0.24
"$tools/icon" "$assets/sticker-cheer.webp" "$assets/icon-companion.png" 0.26
"$tools/icon" "$assets/sticker-fishing.jpg" "$assets/icon-restore.png" 0.27 0.08
"$tools/icon" "$assets/sticker-login.webp" "$assets/icon-import.png" 0.24
"$tools/icon" "$assets/mascot-documents.webp" "$assets/icon-folder.png" 0

/usr/bin/python3 -I - "$theme/theme.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
extra = {"logo-mark": "assets/logo-mark.png", "logo-watermark": "assets/logo-watermark.png",
         "mascot-home": "assets/mascot-home.webp", "mascot-documents": "assets/mascot-documents.webp"}
extra.update({f"icon-{name}": f"assets/icon-{name}.png"
              for name in ("themes", "desktop", "launcher", "companion", "restore", "import", "folder")})
manifest["assets"].update(extra)
open(path, "w").write(json.dumps(manifest, indent=2) + "\n")
PY
printf 'Logo and mascot icons added to %s\n' "$theme"
