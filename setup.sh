#!/usr/bin/env bash
# cachyos-optimus setup: installs the tweaks in modules/ interactively.
#
# Every module is a folder in modules/:
#   modules/<name>/home/...  is copied to  ~/...
#   modules/<name>/root/...  is copied to  /...   (with sudo)
# Text files can contain @PLACEHOLDERS@ that are filled in at install time
# (detected hardware, your home folder...). Files that would be overwritten
# are backed up first to ~/.local/state/cachyos-optimus/backups/<date>/.
#
# Run ./setup.sh --help for the options.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODULES_DIR="$REPO_DIR/modules"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$HOME/.local/state/cachyos-optimus/backups/$STAMP"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

DRY_RUN=0
ASSUME_YES=0
REBOOT_NEEDED=0
LIMINE_SYNC=0
TOKAMAK_SESSION=/opt/tokamak/libexec/tokamak-session
SESSION_SELECT=/usr/bin/steamos-session-select
SESSION_SETTER=/usr/lib/steamos/steam-set-session
PLASMA_THEMES=/usr/share/plasma/desktoptheme
TOKAMAK_SHARE=/opt/tokamak/share
TOKAMAK_PKGS=https://archive.cachyos.org/tokamak
NOTES=()
declare -A VARS=([HOME]="$HOME" [USER]="$USER")

MODULES=(gaming-mode nvidia-gsp mangohud bash-shell steamos-look tokamak startup-movie autostart audio-quantum capture-audio hotspot no-hibernate strata)
declare -A DESC=(
  [gaming-mode]="Gaming Mode on Optimus: Gamescope on the iGPU, nv-run/nv-run-gm/lsfg-overlay wrappers, thermal and GPU-limit services, sudoers rule, Steam UI scaling, Smooth Motion, SteamOS name for Steam"
  [nvidia-gsp]="Disable the NVIDIA GSP firmware (proprietary kernel modules only)"
  [mangohud]="MangoHud config that targets the NVIDIA dGPU"
  [bash-shell]="Replace fish, the CachyOS default shell, with bash (needed for the SteamOS prompt)"
  [steamos-look]="SteamOS look: About this System, fastfetch, app launcher icon, bash prompt"
  [tokamak]="Tokamak (the redesigned Plasma) as the default desktop, with normal Plasma as fallback"
  [startup-movie]="Steam Machine boot intro as the Big Picture / Gaming Mode startup movie"
  [autostart]="Don't autostart Steam and the Arch-Update tray icon in Desktop Mode"
  [audio-quantum]="Fix random audio hitches on Intel 12th Gen (SOF): PipeWire minimum quantum 1024"
  [capture-audio]="Enable audio from the UGREEN 15390 HDMI capture card (udev rule)"
  [hotspot]="Let Wi-Fi hotspot clients through when Docker is installed (+ TTL 64)"
  [no-hibernate]="Disable hibernation and hybrid sleep (suspend to RAM keeps working)"
  [strata]="Strata web UI as a user service, without the AppImage window"
)

# ---------------------------------------------------------------- output ---

if [[ -t 1 ]]; then
  B=$'\e[1m' G=$'\e[32m' Y=$'\e[33m' R=$'\e[31m' C=$'\e[36m' D=$'\e[2m' N=$'\e[0m'
else
  B='' G='' Y='' R='' C='' D='' N=''
fi
header() { printf '\n%s==> %s%s\n' "$B$C" "$*" "$N"; }
ok()     { printf '  %s✓%s %s\n' "$G" "$N" "$*"; }
warn()   { printf '  %s!%s %s\n' "$Y" "$N" "$*"; }
die()    { printf '%sError:%s %s\n' "$R" "$N" "$*" >&2; exit 1; }
note()   { NOTES+=("$*"); }
pretty() { printf '%s' "${1/#"$HOME"/\~}"; }

# Run a command, or only print it with --dry-run.
run() {
  if ((DRY_RUN)); then printf '  %s[dry-run]%s %s\n' "$D" "$N" "$*"; else "$@"; fi
}
srun() { run sudo "$@"; }

# ---------------------------------------------------------------- prompts ---

# ask "Question?" y|n  -> success if the answer is yes
ask() {
  local def=${2:-y} hint ans
  [[ $def == y ]] && hint="[Y/n]" || hint="[y/N]"
  if ((ASSUME_YES)); then
    printf '  %s %s %s\n' "$1" "$hint" "$def"
  else
    read -r -u 3 -p "  $1 $hint " ans || ans=""
    def=${ans:-$def}
  fi
  [[ ${def,,} == y* ]]
}

# ask_value KEY "Question" default  -> stores the answer in VARS[KEY]
ask_value() {
  local ans=""
  if ((ASSUME_YES)); then
    printf '  %s: %s\n' "$2" "$3"
  else
    read -r -u 3 -p "  $2 [$3]: " ans || ans=""
  fi
  VARS[$1]=${ans:-$3}
  [[ -n ${VARS[$1]} ]] || die "a value for '$2' is required"
}

# ------------------------------------------------------------ installation ---

have()       { command -v "$1" >/dev/null 2>&1; }
pkg_missing() { local p; for p in "$@"; do pacman -Qq "$p" >/dev/null 2>&1 || printf '%s ' "$p"; done; }

# Offer to install the pacman packages that are missing.
need_pkgs() {
  local missing
  missing=$(pkg_missing "$@")
  [[ -z $missing ]] && return 0
  if ask "Install missing packages: ${missing% }?" y; then
    # shellcheck disable=SC2086
    srun pacman -S --needed $missing
  else
    warn "Skipped: ${missing% } (this tweak may not work without them)"
  fi
}

sed_escape() { printf '%s' "$1" | sed 's/[|&\\]/\\&/g'; }

# render SRC DST: copy SRC to DST, filling in @PLACEHOLDERS@ in text files.
render() {
  local src=$1 dst=$2 key left
  cp "$src" "$dst"
  grep -Iq . "$src" && grep -qE '@[A-Z_]+@' "$src" || return 0
  for key in "${!VARS[@]}"; do
    sed -i "s|@${key}@|$(sed_escape "${VARS[$key]}")|g" "$dst"
  done
  left=$(grep -oE '@[A-Z_]+@' "$dst" | sort -u | tr '\n' ' ' || true)
  [[ -z $left ]] || die "${src#"$REPO_DIR/"}: no value for ${left% }"
}

# Run "test"/"cmp" on a destination path, with sudo for system paths
# (some of them, like /etc/sudoers.d, are not readable by your user).
as_owner() {
  local as_root=$1; shift
  if ((as_root)) && ! ((DRY_RUN)); then sudo "$@"; else "$@"; fi
}

backup() {
  local dest=$1 as_root=$2
  if ((as_root)); then
    srun mkdir -p "$BACKUP_DIR"
    srun cp -a --parents "$dest" "$BACKUP_DIR"
    srun chown -R "$(id -u):$(id -g)" "$BACKUP_DIR"
  else
    run mkdir -p "$BACKUP_DIR"
    run cp -a --parents "$dest" "$BACKUP_DIR"
  fi
  warn "Previous $(pretty "$dest") saved to $(pretty "$BACKUP_DIR$dest")"
}

# put_file TMP DEST AS_ROOT MODE: install an already rendered file.
put_file() {
  local tmp=$1 dest=$2 as_root=$3 mode=$4
  if as_owner "$as_root" test -e "$dest"; then
    if as_owner "$as_root" cmp -s "$tmp" "$dest"; then
      ok "$(pretty "$dest") ${D}(already up to date)${N}"
      return 0
    fi
    backup "$dest" "$as_root"
  fi
  if ((as_root)); then
    srun install -D -m "$mode" -o root -g root "$tmp" "$dest"
  else
    run install -D -m "$mode" "$tmp" "$dest"
  fi
  ((DRY_RUN)) || ok "$(pretty "$dest")"
}

install_file() {
  local src=$1 dest=$2 as_root=$3 mode=644 tmp
  [[ -x $src ]] && mode=755
  [[ $dest == /etc/sudoers.d/* ]] && mode=440
  tmp=$(mktemp -p "$WORK_DIR")
  render "$src" "$tmp"
  if [[ $dest == /etc/sudoers.d/* ]]; then
    srun visudo -cqf "$tmp" || die "$dest: invalid sudoers syntax, not installed"
  fi
  put_file "$tmp" "$dest" "$as_root" "$mode"
}

# install_tree MODULE: copy modules/MODULE/home to ~ and modules/MODULE/root to /.
install_tree() {
  local dir="$MODULES_DIR/$1" f
  if [[ -d $dir/home ]]; then
    while IFS= read -r -d '' f; do
      install_file "$f" "$HOME/${f#"$dir/home/"}" 0
    done < <(find "$dir/home" -type f -print0 | sort -z)
  fi
  if [[ -d $dir/root ]]; then
    while IFS= read -r -d '' f; do
      install_file "$f" "/${f#"$dir/root/"}" 1
    done < <(find "$dir/root" -type f -print0 | sort -z)
  fi
}

# merge_vars SRC TARGET: merge the KEY=VALUE lines of SRC into the system file
# TARGET (created if missing): existing keys are updated, every other line is kept.
merge_vars() {
  local target=$2 vars tmp line key mode=644
  vars=$(mktemp -p "$WORK_DIR")
  tmp=$(mktemp -p "$WORK_DIR")
  render "$1" "$vars"
  cat "$target" > "$tmp" 2>/dev/null || true
  [[ -e $target ]] && mode=$(stat -c %a "$target")
  while IFS= read -r line; do
    [[ $line =~ ^([A-Za-z_][A-Za-z0-9_]*)= ]] || continue
    key=${BASH_REMATCH[1]}
    awk -v k="$key" -v l="$line" '
      index($0, k "=") == 1 { if (!done) print l; done = 1; next }
      { print }
      END { if (!done) print l }' "$tmp" > "$tmp.new"
    mv "$tmp.new" "$tmp"
  done < "$vars"
  put_file "$tmp" "$target" 1 "$mode"
}

# Value of KEY in a KEY=VALUE file, without quotes
read_var() { sed -n "s/^$2=//p" "$1" 2>/dev/null | tail -1 | sed -E 's/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/'; }

# Limine's tools find the system's boot entry by its name, which defaults to
# PRETTY_NAME from /etc/os-release: after the SteamOS rename limine-snapper-sync
# can't find "SteamOS (Rolling)" in limine.conf, and on the next kernel update
# limine-entry-tool would add a second entry with that name. TARGET_OS_NAME in
# /etc/default/limine (read by both) keeps them on the existing entry.
limine_keep_entry_name() {
  local name conf="" d vars
  [[ -f /etc/default/limine ]] || have limine-entry-tool || have limine-snapper-sync || return 0
  name=$(read_var /etc/default/limine TARGET_OS_NAME)
  [[ -z $name || $name == SteamOS* ]] && name=$(read_var /etc/os-release PRETTY_NAME)
  [[ -z $name || $name == SteamOS* ]] && name="CachyOS"
  ask_value LIMINE_OS "Name of this system's entry in limine.conf (kept by TARGET_OS_NAME)" "$name"
  name=${VARS[LIMINE_OS]}
  if ! ((DRY_RUN)); then
    for d in "$(read_var /etc/default/limine ESP_PATH)" /boot /efi /boot/efi /limine; do
      [[ -n $d ]] && sudo test -f "$d/limine.conf" && { conf="$d/limine.conf"; break; }
    done
    if [[ -z $conf ]]; then
      warn "limine.conf not found: check that \"$name\" is your entry's name"
    elif sudo grep -qxF -e "/$name" -e "/+$name" "$conf"; then
      ok "Entry \"$name\" found in $conf"
    else
      warn "No entry named \"$name\" in $conf: fix TARGET_OS_NAME in /etc/default/limine"
    fi
  fi
  vars=$(mktemp -p "$WORK_DIR")
  printf 'TARGET_OS_NAME="%s"\n' "$name" > "$vars"
  merge_vars "$vars" /etc/default/limine
  LIMINE_SYNC=1
}

# ---------------------------------------------------------------- detection ---

# DRM node of the Intel iGPU, e.g. /dev/dri/card1
detect_igpu() {
  local d
  for d in /sys/class/drm/card*; do
    [[ ${d##*/} =~ ^card[0-9]+$ ]] || continue
    [[ $(cat "$d/device/vendor" 2>/dev/null) == 0x8086 ]] && { echo "/dev/dri/${d##*/}"; return 0; }
  done
  return 0
}

# PCI address of the NVIDIA GPU, e.g. 0000:01:00.0
detect_nvidia_pci() {
  local d
  for d in /sys/bus/pci/devices/*; do
    [[ $(cat "$d/vendor" 2>/dev/null) == 0x10de ]] || continue
    case $(cat "$d/class" 2>/dev/null) in 0x0300*|0x0302*) echo "${d##*/}"; return 0 ;; esac
  done
  return 0
}

detect_wifi_if() {
  local n
  for n in /sys/class/net/*; do
    [[ -d $n/wireless || -e $n/phy80211 ]] && { echo "${n##*/}"; return 0; }
  done
  return 0
}

# Interface with the default route that is not the Wi-Fi one, else the first wired NIC.
detect_uplink_if() {
  local wifi=$1 dev n
  dev=$(ip route show default 2>/dev/null | awk -v w="$wifi" '{for (i = 1; i < NF; i++) if ($i == "dev" && $(i+1) != w) { print $(i+1); exit }}')
  if [[ -z $dev ]]; then
    for n in /sys/class/net/*; do
      [[ -e $n/device && ! -d $n/wireless && ${n##*/} != "$wifi" ]] && { dev=${n##*/}; break; }
    done
  fi
  echo "$dev"
}

is_default() {
  case $1 in
    gaming-mode|steamos-look|startup-movie|autostart|no-hibernate) return 0 ;;
    nvidia-gsp)    have modinfo && modinfo -F license nvidia 2>/dev/null | grep -qx NVIDIA ;;
    mangohud)      have mangohud ;;
    bash-shell)    have fish || [[ $(login_shell) == */fish ]] ;;
    tokamak)       [[ -x $TOKAMAK_SESSION && -f $SESSION_SELECT ]] ;;
    audio-quantum) grep -qi sof /proc/asound/cards 2>/dev/null ;;
    capture-audio) grep -q U15390 /proc/asound/cards 2>/dev/null ;;
    hotspot)       have docker ;;
    *) return 1 ;;
  esac
}

# ------------------------------------------------------------------ modules ---

mod_gaming_mode() {
  need_pkgs gamemode lib32-gamemode
  if ! id -nG "$USER" | tr ' ' '\n' | grep -qx gamemode; then
    if ask "Add $USER to the gamemode group?" y; then
      srun usermod -aG gamemode "$USER"
      REBOOT_NEEDED=1
    fi
  fi
  id -nG "$USER" | tr ' ' '\n' | grep -qx wheel ||
    warn "$USER is not in the wheel group: the sudoers rule (for %wheel) will not apply to you"
  if ! systemctl cat intel-noturbo.service >/dev/null 2>&1; then
    warn "intel-noturbo.service is not installed: nv-run-gm needs it"
    note "Install intel-noturbo for nv-run-gm: https://github.com/ShyVortex/intel-noturbo"
  fi
  [[ -d /sys/devices/platform/hp-wmi ]] ||
    warn "No hp-wmi device: omen-maxfan.service only works on HP Omen/Victus laptops (edit it for your fan controls)"

  local igpu
  igpu=$(detect_igpu)
  if [[ -n $igpu ]]; then
    ok "Intel iGPU detected at $igpu (Gamescope will use it through the stable link /dev/dri/igpu)"
  else
    warn "Intel iGPU not detected: /dev/dri/igpu won't exist and Gamescope will pick a GPU on its own"
  fi
  ask_value STEAM_SCALE "Steam desktop UI scaling factor" "1.5"

  install_tree gaming-mode
  merge_vars "$MODULES_DIR/gaming-mode/environment.vars" /etc/environment

  # Let Steam detect the system as SteamOS: only NAME and PRETTY_NAME change, and a
  # pacman hook keeps them when cachyos-hooks resets them on filesystem updates
  if ask "Name the system SteamOS in /etc/os-release, so Steam detects it as SteamOS (ID stays cachyos)?" y; then
    install_tree gaming-mode/steamos-name
    LIMINE_SYNC=0
    limine_keep_entry_name   # before the rename, so no kernel update can see the new name alone
    if grep -qx 'NAME="SteamOS"' /etc/os-release && grep -qx 'PRETTY_NAME="SteamOS (Rolling)"' /etc/os-release; then
      ok "/etc/os-release already names the system SteamOS"
    else
      backup /etc/os-release 1
      srun /usr/local/lib/cachyos-optimus/steamos-os-release
      ((DRY_RUN)) || ok "/etc/os-release: $(grep '^PRETTY_NAME=' /etc/os-release)"
    fi
    if ((LIMINE_SYNC)) && have limine-snapper-sync &&
       ask "Refresh the Limine snapshot entries now (limine-snapper-sync)?" y; then
      srun systemctl try-restart limine-snapper-watcher.service
      srun limine-snapper-sync
    fi
  fi
  srun systemctl daemon-reload
  # Create /dev/dri/igpu now (a "change" event only re-applies the rules to the existing node)
  srun udevadm control --reload-rules
  [[ -n $igpu ]] && srun udevadm trigger --action=change "/sys/class/drm/${igpu##*/}"
  if [[ -n $igpu ]] && ! ((DRY_RUN)); then
    udevadm settle
    if [[ -e /dev/dri/igpu ]]; then ok "/dev/dri/igpu -> $(readlink -f /dev/dri/igpu)"
    else warn "/dev/dri/igpu was not created yet: check again after the reboot (ls -l /dev/dri/igpu)"
    fi
  fi
  REBOOT_NEEDED=1
  note "Steam launch options: 'nv-run-gm %command%' (Gaming Mode), 'nv-run %command%' (Desktop Mode), empty for the iGPU"
}

mod_nvidia_gsp() {
  local license
  license=$(modinfo -F license nvidia 2>/dev/null || true)
  if [[ -z $license ]]; then
    warn "NVIDIA kernel module not found"
  elif [[ $license != NVIDIA ]]; then
    warn "You are using the open kernel modules ($license): they always use the GSP firmware and ignore this option"
    ask "Install it anyway?" n || return 0
  fi
  install_tree nvidia-gsp
  if ask "Rebuild the initramfs now (the NVIDIA module may be loaded from it)?" y; then
    if have mkinitcpio; then srun mkinitcpio -P
    elif have dracut; then srun dracut --regenerate-all --force
    else warn "No mkinitcpio or dracut found: rebuild your initramfs by hand"
    fi
  fi
  REBOOT_NEEDED=1
}

mod_mangohud() {
  need_pkgs mangohud lib32-mangohud
  local pci
  pci=$(detect_nvidia_pci)
  if [[ -n $pci ]]; then ok "NVIDIA GPU detected at $pci"; else warn "NVIDIA GPU not detected"; fi
  ask_value NVIDIA_PCI "PCI address of the GPU MangoHud should monitor" "${pci:-0000:01:00.0}"
  install_tree mangohud
}

set_launcher_icon() {
  local icon=$1 qdbus js
  qdbus=$(command -v qdbus6 || command -v qdbus || true)
  if [[ -z $qdbus ]] || ! "$qdbus" org.kde.plasmashell /PlasmaShell >/dev/null 2>&1; then
    warn "Plasma is not running here: set the launcher icon by hand (right-click it > Configure... > Icon)"
    note "Application launcher icon: $icon"
    return 0
  fi
  js="panels().forEach(function (p) {
        p.widgets().forEach(function (w) {
          if (['org.kde.plasma.kickoff', 'org.kde.plasma.kicker', 'org.kde.plasma.kickerdash', 'org.kde.plasma.schede'].indexOf(w.type) < 0) return;
          w.currentConfigGroup = ['General'];
          w.writeConfig('icon', '$icon');
          w.reloadConfig();
        });
      });"
  if ((DRY_RUN)); then
    printf '  %s[dry-run]%s set the launcher icon to %s via %s\n' "$D" "$N" "$icon" "$qdbus"
  else
    "$qdbus" org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$js" >/dev/null
    ok "Application launcher icon set"
  fi
}

login_shell() { getent passwd "$USER" | cut -d: -f7; }

mod_bash_shell() {
  local f p others switched=0
  local -a pkgs=()

  # Accounts created with fish may lack bash's startup files
  for f in .bashrc .bash_profile; do
    [[ -e $HOME/$f || ! -f /etc/skel/$f ]] || install_file "/etc/skel/$f" "$HOME/$f" 0
  done

  if [[ $(login_shell) == */bash ]]; then
    ok "bash is already your login shell"
  elif ask "Change your login shell from $(login_shell) to bash?" y; then
    srun chsh -s /usr/bin/bash "$USER"
    switched=1
    note "bash is your login shell from the next login: log out and back in"
  fi
  if grep -lsE '^Command=.*fish' "$HOME"/.local/share/konsole/*.profile >/dev/null; then
    warn "A Konsole profile starts fish explicitly: change its command in Konsole > Settings > Manage Profiles"
  fi

  for p in cachyos-fish-config fish-autopair fish-pure-prompt fisher fish; do
    if pacman -Qq "$p" >/dev/null 2>&1; then pkgs+=("$p"); fi
  done
  if ((${#pkgs[@]} == 0)); then
    ok "fish is not installed"
    return 0
  fi

  # An account whose login shell doesn't exist can't log in: keep fish if any uses it
  others=$(getent passwd | awk -F: '$7 ~ /\/fish$/ { print $1 }')
  # In a dry run the change above didn't really happen
  if ((DRY_RUN && switched)); then others=$(grep -vxF "$USER" <<<"$others" || true); fi
  if [[ -n $others ]]; then
    warn "fish not removed: it is still the login shell of ${others//$'\n'/, }"
    return 0
  fi

  ask "Remove fish (${pkgs[*]})?" y || return 0
  # -R and not -Rs: -s would also remove bat, eza and other tools that
  # cachyos-fish-config pulled in
  if srun pacman -R "${pkgs[@]}"; then
    note "fish: anything you added to ~/.config/fish (PATH, aliases) must be moved to ~/.bashrc by hand; the folder was left in place"
    note "fish: tools installed with it (bat, eza...) are now orphans: to keep them when you clean up orphans, run 'sudo pacman -D --asexplicit bat eza'"
  else
    warn "fish was not removed"
  fi
}

mod_steamos_look() {
  need_pkgs fastfetch
  install_tree steamos-look

  local src='[ -f ~/.config/cachyos-optimus/bashrc.sh ] && . ~/.config/cachyos-optimus/bashrc.sh'
  if [[ ! -f $HOME/.bashrc ]]; then
    warn "No ~/.bashrc: skipping the bash prompt (./setup.sh bash-shell creates it)"
  elif grep -qF 'cachyos-optimus/bashrc.sh' "$HOME/.bashrc"; then
    ok "~/.bashrc already loads the SteamOS prompt"
  elif ask "Use the SteamOS-style prompt in bash (adds one line to ~/.bashrc)?" y; then
    backup "$HOME/.bashrc" 0
    if ((DRY_RUN)); then
      printf '  %s[dry-run]%s append to ~/.bashrc: %s\n' "$D" "$N" "$src"
    else
      printf '\n# SteamOS-style prompt (cachyos-optimus)\n%s\n' "$src" >> "$HOME/.bashrc"
      ok "~/.bashrc updated"
    fi
  fi

  ask "Set the Steam Deck logo as the application launcher icon?" y &&
    set_launcher_icon "$HOME/.local/share/icons/distributor-logo-steamdeck.svg"
  note "System Settings > About this System now shows SteamOS: reopen System Settings if it was open"
}

# set_startup_movie VDF LOCALPATH: print VDF with InstallConfigStore > Customization >
# StartupMovie pointing at LOCALPATH (relative to Steam's config folder). Only that
# block changes: it is replaced if present, otherwise created.
set_startup_movie() {
  awk -v path="$2" '
    function tabs(n,   t) { t = ""; while (n-- > 0) t = t "\t"; return t }
    function movie(d) {
      return tabs(d) "\"StartupMovie\"\n" tabs(d) "{\n" \
             tabs(d+1) "\"MovieID\"\t\t\"0\"\n" tabs(d+1) "\"LocalPath\"\t\t\"" path "\"\n" tabs(d) "}"
    }
    function where(   i, p) { p = ""; for (i = 1; i <= depth; i++) p = p "/" stack[i]; return p }
    {
      line = $0; t = line; gsub(/^[ \t]+|[ \t]+$/, "", t)
      if (skip) {                                   # inside the old StartupMovie block
        if (t == "{") skip++; else if (t == "}" && --skip == 1) skip = 0
        next
      }
      if (t ~ /^"[^"]*"$/) {                        # a key that opens a block
        key = t
        if (key == "\"StartupMovie\"" && where() == "/\"InstallConfigStore\"/\"Customization\"") {
          print movie(depth); done = 1; skip = 1; next
        }
      } else if (t == "{") {
        stack[++depth] = key
      } else if (t == "}") {
        if (!done && where() == "/\"InstallConfigStore\"/\"Customization\"") { print movie(depth); done = 1 }
        if (!done && where() == "/\"InstallConfigStore\"") {
          print tabs(depth) "\"Customization\"\n" tabs(depth) "{\n" movie(depth+1) "\n" tabs(depth) "}"; done = 1
        }
        depth--
      }
      print line
    }
    END { if (!done) exit 1 }' "$1"
}

steam_running() { pgrep -x steam >/dev/null 2>&1 || pgrep -f 'ubuntu12_32/steam( |$)' >/dev/null 2>&1; }

mod_startup_movie() {
  local movie="/uioverrides/movies/Steam Machine.webm"
  local vdf="$HOME/.local/share/Steam/config/config.vdf" tmp i
  [[ -d $HOME/.local/share/Steam ]] || warn "Steam's folder (~/.local/share/Steam) was not found: start Steam once first"
  install_tree startup-movie

  if [[ ! -f $vdf ]]; then
    warn "No Steam config yet: start Steam once, then run ./setup.sh startup-movie again"
    return 0
  fi
  tmp=$(mktemp -p "$WORK_DIR")
  set_startup_movie "$vdf" "$movie" > "$tmp" || die "could not find InstallConfigStore in $(pretty "$vdf")"
  if cmp -s "$tmp" "$vdf"; then ok "Startup movie already selected"; return 0; fi

  # Steam writes config.vdf when it exits, which would undo the change
  if steam_running; then
    if ask "Steam is running and would overwrite the setting when it exits. Close Steam now?" y; then
      run steam -shutdown >/dev/null 2>&1 || true
      if ! ((DRY_RUN)); then
        for ((i = 0; i < 60; i++)); do steam_running || break; sleep 1; done
        steam_running && die "Steam is still running: close it and run ./setup.sh startup-movie again"
        set_startup_movie "$vdf" "$movie" > "$tmp"   # Steam may have just rewritten it
      fi
    else
      warn "Skipped selecting the movie: close Steam and run ./setup.sh startup-movie again"
      return 0
    fi
  fi
  put_file "$tmp" "$vdf" 0 "$(stat -c %a "$vdf")"
  ok "Startup movie set to Steam Machine"
}

mod_tokamak() {
  local f
  for f in "$SESSION_SELECT" "$SESSION_SETTER"; do
    [[ -f $f ]] || { warn "$f not found: this needs CachyOS with Gaming Mode (gamescope-session-cachyos). Skipped"; return 0; }
  done
  if ! grep -qE 'steam-set-session (plasma|tokamak-default)\.desktop' "$SESSION_SELECT"; then
    warn "$SESSION_SELECT looks different than expected. Skipped"
    return 0
  fi

  tokamak_packages
  if [[ ! -x $TOKAMAK_SESSION ]]; then
    warn "Tokamak is not installed in /opt/tokamak"
    note "Tokamak: install it (see the README), then run ./setup.sh tokamak"
    return 0
  fi

  # Same check the session does at every login, before changing anything
  if ! bash "$MODULES_DIR/tokamak/root/usr/local/bin/tokamak-or-plasma" --check; then
    warn "Tokamak can't start on this system (see above): nothing was changed"
    note "Tokamak: update it, then run ./setup.sh tokamak"
    return 0
  fi

  install_tree tokamak
  srun /usr/local/bin/tokamak-default-patch           # "Switch to Desktop"
  srun "$SESSION_SETTER" tokamak-default.desktop      # automatic login
  note "Tokamak: log out to enter it. To go back to Plasma: sudo bash modules/tokamak/undo.sh"

  tokamak_share_settings
  if ask "Add the Tokamak wallpapers missing from the CachyOS package (45 MB)?" y; then
    run bash "$MODULES_DIR/tokamak/wallpapers.sh"
  fi
  if ask "Keep the taskbar icons of minimized apps opaque (Tokamak fades them)?" y; then
    tokamak_taskbar
  fi
  if ask "Show the focused app and open panel popups with a tint and a line, instead of filled with color?" y; then
    tokamak_focus
  fi
  if systemctl --user -q is-active plasma-plasmashell.service 2>/dev/null &&
     ask "Restart the Plasma panel now to apply the changes to the taskbar?" y; then
    run systemctl --user restart plasma-plasmashell.service
  fi
}

# Install or update Tokamak from the testing packages of CachyOS. They are not in a
# repository, so pacman -Syu doesn't update them. pacman checks their signatures,
# because it downloads them itself.
tokamak_packages() {
  local latest installed p question def=n
  local -a names=(qt desktop applications) urls=()
  installed=$(pacman -Q tokamak-desktop 2>/dev/null | cut -d' ' -f2 || true)
  if [[ -z $installed && -x $TOKAMAK_SESSION ]]; then
    warn "Tokamak was not installed with pacman: to switch to the packages of CachyOS, see the README"
    return 0
  fi

  latest=$(curl -fsSL --max-time 20 "$TOKAMAK_PKGS/" 2>/dev/null |
    grep -oE 'tokamak-desktop-[0-9.]+-[0-9]+-x86_64\.pkg\.tar\.zst' |
    sed -E 's/^tokamak-desktop-(.*)-x86_64.*/\1/' | sort -Vu | tail -1 || true)
  if [[ -z $latest ]]; then
    warn "No Tokamak packages found at $TOKAMAK_PKGS"
    return 0
  fi
  if [[ -n $installed ]]; then
    if (($(vercmp "$latest" "$installed") <= 0)); then
      ok "Tokamak $installed ${D}(already up to date)${N}"
      return 0
    fi
    question="Update Tokamak from $installed to $latest?" def=y
    for p in studio office merkuro; do
      if pacman -Qq "tokamak-$p" >/dev/null 2>&1; then names+=("$p"); fi
    done
  else
    question="Install Tokamak $latest (experimental, testing packages of CachyOS)?"
  fi
  ask "$question" "$def" || return 0
  for p in "${names[@]}"; do urls+=("$TOKAMAK_PKGS/tokamak-$p-$latest-x86_64.pkg.tar.zst"); done
  srun pacman -U "${urls[@]}" || warn "The Tokamak packages were not installed"
}

# The session of the CachyOS package keeps every setting, also those of the other apps,
# in ~/.config/tokamak. A link to ~/.config itself makes it use your normal settings.
tokamak_share_settings() {
  local dir="$HOME/.config/tokamak"
  grep -qE '^export XDG_CONFIG_HOME=.*/tokamak' "$TOKAMAK_SESSION" || return 0
  if [[ -L $dir ]]; then
    ok "~/.config/tokamak ${D}(already linked)${N}"
    return 0
  fi
  ask "Use your normal Plasma and app settings in Tokamak, instead of separate ones?" y || return 0
  # Its panel would write the separate settings over the normal ones when it closes
  if [[ ${TOKAMAK:-} == 1 ]]; then
    warn "Tokamak is running: the settings can only be linked from normal Plasma"
    note "Tokamak settings: run 'sudo bash modules/tokamak/undo.sh', log out, and run ./setup.sh tokamak from normal Plasma"
    return 0
  fi
  if [[ -e $dir ]]; then
    run mkdir -p "$BACKUP_DIR$HOME/.config"
    run mv "$dir" "$BACKUP_DIR$dir"
    warn "Separate settings of Tokamak moved to $(pretty "$BACKUP_DIR$dir")"
  fi
  run mkdir -p "$HOME/.config"
  run ln -s . "$dir"
  ((DRY_RUN)) || ok "~/.config/tokamak -> ~/.config"
}

# put_tree SRC DEST: make DEST, a folder in your home, an exact copy of SRC.
put_tree() {
  if diff -rq "$1" "$2" >/dev/null 2>&1; then
    ok "$(pretty "$2") ${D}(already up to date)${N}"
    return 0
  fi
  if [[ -e $2 ]]; then
    backup "$2" 0
    run rm -rf "$2"
  fi
  run mkdir -p "${2%/*}"
  run cp -r "$1" "$2"
  ((DRY_RUN)) || ok "$(pretty "$2")"
}

# Tokamak fills the focused app and the panel buttons with an open popup with the accent
# color. taskbar/taskbar.css is added to a copy of its style, which hides the installed
# one: run this again after an update of Tokamak.
tokamak_focus() {
  local src="$TOKAMAK_SHARE/union/styles/tokamak" new="$WORK_DIR/union-tokamak"
  if [[ ! -f $src/contents/css/style.css ]]; then
    warn "$src not found: panel buttons left as they are"
    return 0
  fi
  rm -rf "$new"
  cp -r "$src" "$new"
  chmod -R u+rwX "$new"
  cp "$MODULES_DIR/tokamak/taskbar/taskbar.css" "$new/contents/css/"
  printf '\n@import "taskbar.css";\n' >> "$new/contents/css/style.css"
  put_tree "$new" "$HOME/.local/share/union/styles/tokamak"
}

# Tokamak fades the icons of minimized apps when the Plasma theme has the graphics
# "panel-*-active-tab" in widgets/tabbar. Themes without that file get it from Tokamak's
# default theme, so give them the stock one, which doesn't have them. That also turns off
# the bars below the icons: taskbar/tasks.svg draws them instead.
tokamak_taskbar() {
  local themes="$HOME/.local/share/plasma/desktoptheme" tabbar="$PLASMA_THEMES/default/widgets/tabbar.svgz"
  local t f tasks
  if [[ ! -f $tabbar ]]; then
    warn "$tabbar not found: taskbar icons left as they are"
    return 0
  fi
  tasks=$(mktemp -p "$WORK_DIR")
  gzip -nc "$MODULES_DIR/tokamak/taskbar/tasks.svg" > "$tasks"

  for t in Vapor breeze-dark breeze-light; do
    [[ -d $PLASMA_THEMES/$t ]] || continue
    # The whole theme: a folder in ~ without its metadata would hide the system's one
    while IFS= read -r -d '' f; do
      put_file "$f" "$themes/$t/${f#"$PLASMA_THEMES/$t/"}" 0 644
    done < <(find "$PLASMA_THEMES/$t" -type f -print0 | sort -z)
    put_file "$tabbar" "$themes/$t/widgets/tabbar.svgz" 0 644
    put_file "$tasks" "$themes/$t/widgets/tasks.svgz" 0 644
  done
  # Tokamak's own theme draws the bars by itself
  if [[ -f $TOKAMAK_SHARE/plasma/desktoptheme/union/metadata.json ]]; then
    f="$WORK_DIR/theme-union"
    rm -rf "$f"
    cp -r "$TOKAMAK_SHARE/plasma/desktoptheme/union" "$f"
    chmod -R u+rwX "$f"
    mkdir -p "$f/widgets"
    cp "$tabbar" "$f/widgets/tabbar.svgz"
    put_tree "$f" "$themes/union"
  fi
}

mod_autostart() {
  install_tree autostart
}

mod_audio_quantum() {
  install_tree audio-quantum
  if ask "Restart PipeWire now to apply it?" y; then
    run systemctl --user restart pipewire pipewire-pulse wireplumber
  fi
}

mod_capture_audio() {
  need_pkgs alsa-utils
  srun bash "$MODULES_DIR/capture-audio/setup-ugreen-audio.sh"
}

mod_hotspot() {
  have docker || warn "Docker is not installed: this fix is only needed when it is"
  have nft || need_pkgs nftables
  local wifi uplink
  wifi=$(detect_wifi_if)
  uplink=$(detect_uplink_if "$wifi")
  ask_value WIFI_IF "Interface running the hotspot (Wi-Fi)" "${wifi:-wlan0}"
  ask_value UPLINK_IF "Interface with the internet connection" "${uplink:-eno1}"
  install_tree hotspot
  if ask "Restart NetworkManager now (drops your connection for a moment)?" n; then
    srun systemctl restart NetworkManager
  else
    note "Hotspot fix: turn the hotspot off and on again to apply it"
  fi
}

mod_no_hibernate() {
  install_tree no-hibernate
  REBOOT_NEEDED=1
}

mod_strata() {
  [[ :$PATH: == *":$HOME/.local/bin:"* ]] || warn "~/.local/bin is not in your PATH: run ~/.local/bin/strata-update by its full path"
  install_tree strata
  run systemctl --user daemon-reload
  if ask "Download and install the latest Strata release now?" y; then
    run "$HOME/.local/bin/strata-update"
  fi
  if [[ -d $HOME/.local/opt/strata ]] || ((DRY_RUN)); then
    run systemctl --user enable --now strata-web
    note "Strata: open http://127.0.0.1:47831 (guide: modules/strata/README.md)"
  else
    note "Strata: run 'strata-update', then 'systemctl --user enable --now strata-web'"
  fi
}

# --------------------------------------------------------------------- main ---

usage() {
  cat <<EOF
Usage: ./setup.sh [options] [module...]

Installs the tweaks of this repository. Without arguments it asks about each
module; name modules (or use --all) to install only those.

Options:
  -l, --list      List the modules and exit
  -a, --all       Install every module
  -y, --yes       Don't ask: accept the default answer to every question
  -n, --dry-run   Show what would be done without changing anything
  -h, --help      Show this help

Example: ./setup.sh gaming-mode mangohud
EOF
}

list_modules() {
  local m
  for m in "${MODULES[@]}"; do printf '  %s%-14s%s %s\n' "$B" "$m" "$N" "${DESC[$m]}"; done
}

main() {
  local all=0 m
  local -a selected=()
  while (($#)); do
    case $1 in
      -l|--list)    list_modules; exit 0 ;;
      -a|--all)     all=1 ;;
      -y|--yes)     ASSUME_YES=1 ;;
      -n|--dry-run) DRY_RUN=1 ;;
      -h|--help)    usage; exit 0 ;;
      -*)           usage >&2; exit 2 ;;
      *)            [[ -v DESC[$1] ]] || die "unknown module '$1' (see --list)"; selected+=("$1") ;;
    esac
    shift
  done

  ((EUID != 0)) || die "run this as your normal user, not as root: it asks for sudo when needed"
  have pacman || die "pacman not found: this setup is for CachyOS / Arch Linux"
  if ! { exec 3</dev/tty; } 2>/dev/null; then
    ((ASSUME_YES)) || warn "No terminal available: using the default answers"
    ASSUME_YES=1
  fi

  printf '%sCachyOS Optimus tweaks%s\n' "$B" "$N"
  ((DRY_RUN)) && printf '%sDry run: nothing will be changed.%s\n' "$Y" "$N"

  if ((all)); then
    selected=("${MODULES[@]}")
  elif ((${#selected[@]} == 0)); then
    header "Choose the modules to install"
    for m in "${MODULES[@]}"; do
      printf '\n  %s%s%s: %s\n' "$B" "$m" "$N" "${DESC[$m]}"
      if is_default "$m"; then ask "Install?" y && selected+=("$m")
      else ask "Install?" n && selected+=("$m")
      fi
    done
  fi
  ((${#selected[@]})) || { echo "Nothing selected."; exit 0; }

  header "Selected: ${selected[*]}"
  ask "Continue?" y || exit 0
  # Ask for the sudo password up front, unless only home-folder modules were chosen
  for m in "${selected[@]}"; do
    case $m in autostart|startup-movie) ;; *) ((DRY_RUN)) || sudo -v || die "sudo is required"; break ;; esac
  done

  for m in "${selected[@]}"; do
    header "$m"
    "mod_${m//-/_}"
  done

  header "Done"
  for m in "${NOTES[@]}"; do printf '  • %s\n' "$m"; done
  [[ -d $BACKUP_DIR ]] && printf '  • Replaced files were backed up to %s\n' "$(pretty "$BACKUP_DIR")"
  ((REBOOT_NEEDED)) && printf '\n  %sReboot to apply every change.%s\n' "$B$Y" "$N"
  return 0
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
