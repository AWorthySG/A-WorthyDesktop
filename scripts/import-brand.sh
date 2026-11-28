#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
if [[ $# -lt 1 || $# -gt 3 ]]; then
    printf 'Usage: %s DESIGN_SYSTEM.zip [output-directory] [BABY_SPRITE.png]\n' "$0" >&2
    exit 64
fi
archive=$1
output=${2:-"$repo/private-assets/theme"}
sprite=${3:-}
mkdir -p "$output/assets"
output=$(cd "$output" && pwd)

python3 - "$archive" "$output" "$sprite" <<'PY'
import json
from pathlib import Path
import sys
import zipfile

archive, output, sprite = sys.argv[1:]
output = Path(output)
with zipfile.ZipFile(archive) as brand:
    source = json.loads(brand.read("A-Worthy/tokens.json"))
    assert source["name"] == "A-Worthy" and source["version"] == 1
    assets = output / "assets"
    (assets / "brand-mark.jpeg").write_bytes(brand.read("A-Worthy/assets/Logos/logo-aworthy.jpeg"))

roles = set("bg bg-sidebar bg-card bg-muted bg-hover text text-sec ink ink-shadow accent accent-ink".split())
colors = {token["name"]: token["value"] for token in source["color"]["tokens"] if token["name"] in roles}

def palette(mode):
    return {"colors": {name: value[mode] if isinstance(value, dict) else value for name, value in colors.items()}}

manifest = {
    "version": 1,
    "id": "a-worthy",
    "name": "A-Worthy Education",
    "light": palette("light"),
    "dark": palette("dark"),
    "assets": {
        "brand-mark": "assets/brand-mark.jpeg",
        "brand-badge": "assets/brand-badge.png",
        "wallpaper-light": "assets/wallpaper-light.png",
        "wallpaper-dark": "assets/wallpaper-dark.png",
        "folder-light": "assets/folder-light.png",
        "folder-dark": "assets/folder-dark.png",
    },
}
if sprite:
    data = Path(sprite).read_bytes()
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError("Baby sprite must be a PNG image")
    (assets / "baby.png").write_bytes(data)
    manifest["assets"]["mascot"] = "assets/baby.png"

(output / "theme.json").write_text(json.dumps(manifest, indent=2) + "\n")
PY
xcrun swift "$repo/scripts/render-brand.swift" "$output"
printf 'Private theme prepared in %s\n' "$output"
