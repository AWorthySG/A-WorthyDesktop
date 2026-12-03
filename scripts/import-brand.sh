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
sticker_files = {
    "celebrate": "sticker-celebrate.jpg",
    "cheer": "sticker-cheer.webp",
    "dad": "sticker-dad.webp",
    "fishing": "sticker-fishing.jpg",
    "login": "sticker-login.webp",
    "reading": "sticker-reading.webp",
    "wave": "sticker-wave.jpg",
}
# Subject and section mascots from the LMS icon pack, shown in the main window.
lms_mascots = (
    "english mathematics economics biology chemistry general_paper subjects search "
    "classes_groups topic_checklist revision_tools resource_library calendar_lessons settings"
).split()
with zipfile.ZipFile(archive) as brand:
    source = json.loads(brand.read("A-Worthy/tokens.json"))
    assert source["name"] == "A-Worthy" and source["version"] == 1
    assets = output / "assets"
    (assets / "brand-mark.jpeg").write_bytes(brand.read("A-Worthy/assets/Logos/logo-aworthy.jpeg"))
    for filename in sticker_files.values():
        (assets / filename).write_bytes(brand.read(f"A-Worthy/assets/Mascots/{filename}"))
    (assets / "mascot-home.webp").write_bytes(
        brand.read("A-Worthy/assets/Mascot icons/lms/dashboard_home.webp")
    )
    (assets / "mascot-documents.webp").write_bytes(
        brand.read("A-Worthy/assets/Mascot icons/board/documents.webp")
    )
    for name in lms_mascots:
        (assets / f"mascot-{name}.webp").write_bytes(
            brand.read(f"A-Worthy/assets/Mascot icons/lms/{name}.webp")
        )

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
        "launcher-icon": "assets/launcher-icon.png",
        "wallpaper-light": "assets/wallpaper-light.png",
        "wallpaper-dark": "assets/wallpaper-dark.png",
        "folder-light": "assets/folder-light.png",
        "folder-dark": "assets/folder-dark.png",
        **{f"sticker-{pose}": f"assets/{filename}" for pose, filename in sticker_files.items()},
        **{f"mascot-{name}": f"assets/mascot-{name}.webp" for name in lms_mascots},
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
