#!/usr/bin/env bash
# Make normal Plasma the default desktop again (Tokamak itself stays installed).
#   sudo bash modules/tokamak/undo.sh
set -euo pipefail

SELECT=/usr/bin/steamos-session-select
SETTER=/usr/lib/steamos/steam-set-session

[[ $EUID -eq 0 ]] || { echo "Run this with sudo."; exit 1; }

[[ ! -f $SELECT ]] || sed -i 's#\(steam-set-session \)tokamak-default\.desktop#\1plasma.desktop#' "$SELECT"
[[ ! -x $SETTER ]] || "$SETTER" plasma.desktop
rm -f /etc/pacman.d/hooks/tokamak-default.hook /usr/local/bin/tokamak-default-patch \
      /usr/share/wayland-sessions/tokamak-default.desktop /usr/local/bin/tokamak-or-plasma
echo "Done. Normal Plasma is the default desktop again."
