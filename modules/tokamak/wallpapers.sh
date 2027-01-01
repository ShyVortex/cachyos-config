#!/usr/bin/env bash
# Copy Tokamak's wallpapers to ~/.local/share/wallpapers: the package of CachyOS only has Glass Tokamak.
# The others are in the wallpapers/ folder next to this script. setup.sh runs it too.
#   bash modules/tokamak/wallpapers.sh
set -euo pipefail
((EUID)) || { echo "Run this as your normal user, not as root."; exit 1; }

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/wallpapers"
DEST="${XDG_DATA_HOME:-$HOME/.local/share}/wallpapers"

new=0
mkdir -p "$DEST"
for w in "$SRC"/*/; do
    w=${w%/}
    name=${w##*/}
    [[ -e $DEST/$name ]] && continue   # already there
    cp -r "$w" "$DEST/"
    echo "  + $name"
    new=$((new + 1))
done
echo "  $new new wallpapers copied to $DEST"
