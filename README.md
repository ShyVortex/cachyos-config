# CachyOS Gaming Mode on NVIDIA Optimus Laptops (Intel + NVIDIA)

> **⚠️ Important Disclaimer**
>
> These files are the result of a **strictly personal configuration** tailored to a specific hardware setup (HP Omen, i7-12700H, RTX 3080 Ti Laptop). They **may not work on other devices** out of the box. The setup script detects what it can (GPUs, network interfaces) and asks you to confirm, but read what each module does before installing it, and adapt the hardware-specific parts (especially the fan control service) if necessary.

This repository configures the **Gaming Mode (Gamescope)** of CachyOS (Deckify) for laptops with NVIDIA Optimus hybrid graphics, and collects a few other fixes and tweaks for the same machine. The main problems it solves:

1. A black screen when launching Gaming Mode without an external monitor connected (Gamescope tries to hook into the NVIDIA GPU).
2. Games launching on the integrated Intel GPU, ignoring `prime-run`, because of Proton's isolated containers (*pressure-vessel*).

The solution is to run the Steam interface on the Intel GPU (which physically drives the laptop's internal screen) and use wrapper commands that "wake up" the NVIDIA GPU, apply thermal protections and inject the correct drivers only when a game launches.

## Quick start

```bash
git clone https://github.com/ShyVortex/cachyos-config.git
cd cachyos-config
./setup.sh
```

The script asks about each module, installs the selected ones, and tells you at the end if a reboot is needed. Run it as your normal user: it asks for `sudo` when it needs it.

| Command | What it does |
|---|---|
| `./setup.sh` | Asks about each module (the default answer depends on the detected hardware) |
| `./setup.sh gaming-mode mangohud` | Installs only the named modules |
| `./setup.sh --all` | Installs every module |
| `./setup.sh --list` | Lists the modules |
| `./setup.sh --dry-run` | Shows what would be done without changing anything |
| `./setup.sh --yes` | Accepts the default answer to every question |

The script is safe to run again after pulling updates: files that are already up to date are skipped, and every file it would replace is first backed up to `~/.local/state/cachyos-optimus/backups/<date>/`. To undo a change, copy the backup back (or delete the installed file if there was no previous one).

### Prerequisites

* **intel-noturbo:** the `nv-run-gm` wrapper uses the `intel-noturbo` service to manage CPU temperatures. Install it from [https://github.com/ShyVortex/intel-noturbo](https://github.com/ShyVortex/intel-noturbo) before using it (the setup warns you if it is missing).
* **Hybrid mode:** your hardware manager (e.g. envycontrol or supergfxctl) must be set to **Hybrid** mode.

Packages the modules depend on (`gamemode`, `mangohud`, `alsa-utils`...) are offered for installation by the setup when they are missing.

## Modules

| Module | What it does | Needs a reboot |
|---|---|---|
| [`gaming-mode`](#gaming-mode) | Gamescope on the Intel iGPU, NVIDIA wrappers, thermal and GPU-limit services, sudoers rule, Steam UI scaling, Smooth Motion, SteamOS name for Steam | Yes |
| [`nvidia-gsp`](#nvidia-gsp) | Disables the NVIDIA GSP firmware (proprietary kernel modules only) | Yes |
| [`mangohud`](#mangohud) | MangoHud configuration that targets the NVIDIA dGPU | No |
| [`bash-shell`](#bash-shell) | Replaces fish, the CachyOS default shell, with bash | No (log out and back in) |
| [`steamos-look`](#steamos-look) | Makes the system look like SteamOS: About this System, fastfetch, launcher icon, bash prompt | No |
| [`tokamak`](#tokamak) | Makes Tokamak, the redesigned Plasma, the default desktop, with normal Plasma as fallback | No (log out and back in) |
| [`startup-movie`](#startup-movie) | Plays the Steam Machine boot intro when Big Picture or Gaming Mode starts | No |
| [`autostart`](#autostart) | Stops Steam and the Arch-Update tray icon from starting with Desktop Mode | No |
| [`audio-quantum`](#audio-quantum) | Fixes random audio hitches on Intel 12th Gen (SOF audio) | No |
| [`capture-audio`](#capture-audio) | Enables audio from a UGREEN 15390 HDMI capture card | No |
| [`hotspot`](#hotspot) | Lets Wi-Fi hotspot clients reach the internet when Docker is installed | No |
| [`no-hibernate`](#no-hibernate) | Disables hibernation (suspend to RAM keeps working) | Yes |
| [`strata`](#strata) | Runs the Strata web UI as a user service, without the AppImage window | No |

### gaming-mode

**Gamescope on the Intel GPU.** To stop the Gamescope session from crashing or showing a black screen while it looks for NVIDIA video outputs, `~/.config/environment.d/10-gamescope-session.conf` sets `WLR_DRM_DEVICES=/dev/dri/igpu`. That is a stable link to the Intel iGPU, created by the udev rule `/etc/udev/rules.d/70-igpu-symlink.rules`: the iGPU's own `/dev/dri/cardN` number can change between boots, kernels and drivers, so pointing at it directly (e.g. `card2`) can break Gaming Mode after an update.

To check the link (it should point at the iGPU's `cardN`):
```bash
ls -l /dev/dri/igpu
```

**Wrapper commands** (installed to `/usr/local/bin/`). Two separate scripts avoid state conflicts between Desktop Mode and Gaming Mode:

* `nv-run`: injects the NVIDIA drivers only (best for Desktop Mode).
* `nv-run-gm`: injects the NVIDIA drivers **and** disables CPU Turbo Boost, sets the fans to maximum speed and applies custom GPU frequency limits while the game runs (best for Gaming Mode).
* `lsfg-overlay` (bonus, not NVIDIA-related): lets MangoHud see the frames generated by Lossless Scaling.

**Thermal services** (installed to `/etc/systemd/system/`): `omen-maxfan.service` (HP Omen fans at maximum speed, through `hp-wmi`) and `nvidia-limits.service` (GPU clock limits with `nvidia-smi`). The fan service only works on HP laptops with `hp-wmi`, and the clock limits are tuned for an RTX 3080 Ti Laptop: edit them for your hardware.

**Sudoers rule** (`/etc/sudoers.d/gaming-tweaks`). It lets the wrappers start/stop these services and run `nvidia-smi` without asking for a password, which would break the Gaming Mode UI. It applies to the `wheel` group and is checked with `visudo` before it is installed.

**Environment variables** merged into `/etc/environment` (other lines in that file are kept): `STEAM_FORCE_DESKTOPUI_SCALING` (Steam UI scaling, asked by the setup, default `1.5`) and `NVPRESENT_ENABLE_SMOOTH_MOTION=1` (NVIDIA Smooth Motion).

**SteamOS name for Steam** (optional, the setup asks). Steam reads `/etc/os-release` to know which system it runs on, so the setup sets only `NAME="SteamOS"` and `PRETTY_NAME="SteamOS (Rolling)"` there. `ID=cachyos` and `ID_LIKE=arch` stay as they are, so pacman, updates and the tools that check the distribution are not affected. No package owns `/etc/os-release` on CachyOS (`pacman -Qo /etc/os-release`), but `cachyos-hooks` resets these two lines every time `filesystem` or `cachyos-hooks` is updated. The pacman hook `/etc/pacman.d/hooks/zz-steamos-os-release.hook` runs right after it (hooks run in file name order) and sets them back with `/usr/local/lib/cachyos-optimus/steamos-os-release`. To undo it, delete the hook and run `sudo /usr/share/libalpm/scripts/cachyos-branding os-release`.

With the **Limine** bootloader, the rename needs one more setting. `limine-entry-tool` (which adds the kernels on every kernel update) and `limine-snapper-sync` (snapshot entries) find this system's boot entry by its name, which defaults to `PRETTY_NAME`. After the rename, `limine-snapper-sync` fails with *Target OS name 'SteamOS (Rolling)' not found in /boot/limine.conf*, and the next kernel update would add a second entry named "SteamOS (Rolling)". So, before the rename, the setup sets `TARGET_OS_NAME` in `/etc/default/limine` (read by both tools) to the name of the existing entry, `CachyOS` by default, and checks that `limine.conf` has it. It then offers to refresh the snapshot entries:
```bash
sudo systemctl try-restart limine-snapper-watcher.service
sudo limine-snapper-sync
```

The setup also installs `gamemode` and `lib32-gamemode` and adds you to the `gamemode` group.

#### How to use the wrappers in Steam

Go to the game's **Properties** -> **General** and scroll down to the **Launch Options** field.

* **Gaming Mode (NVIDIA + automatic thermals):** `nv-run-gm %command%`
* **Desktop Mode (NVIDIA only):** `nv-run %command%` (assuming you manage your fans by hand, from a GUI).
* **Battery saving (Intel iGPU):** leave the launch options empty. The game starts on the Intel GPU without waking up the dedicated graphics or the loud fans.
* **Lossless Scaling frame generation with MangoHud:** put `lsfg-overlay` before the other commands, e.g. `lsfg-overlay nv-run-gm %command%`.

Some games need extra launch options: see [`games/`](games/) (e.g. [The Last of Us Part I](games/The%20Last%20of%20Us%20Part%20I/GUIDE.md)).

### nvidia-gsp

Installs `/etc/modprobe.d/nvidia-gsp.conf` (`NVreg_EnableGpuFirmware=0`), which makes the driver run its own code instead of offloading it to the GPU System Processor firmware. On some GPUs and drivers this reduces stutters and makes the desktop more responsive. The setup then offers to rebuild the initramfs (`mkinitcpio -P`), since the NVIDIA module can be loaded from it.

> **Note:** This option only works with the **proprietary** kernel modules, such as the legacy `nvidia-580xx` drivers this was set up with. The open kernel modules (`nvidia-open`, license "Dual MIT/GPL"), which recent drivers use, always run the GSP firmware and ignore it: the file is harmless there, but has no effect. The setup checks `modinfo -F license nvidia`, warns you, and asks before installing it.

To verify after a reboot (it should show `N/A`):
```bash
nvidia-smi -q | grep -i "GSP Firmware"
```

### mangohud

Installs `~/.config/MangoHud/MangoHud.conf`: a horizontal overlay with GPU/CPU/RAM stats, FPS limiter presets (`F1`) and hotkeys (`Shift_L+F2` logging, `Shift_R+F11` position, `Control_R+<` toggle). It targets the NVIDIA GPU by its PCI address (detected by the setup), so the overlay shows the dGPU stats even though the iGPU drives the screen. In Desktop Mode, `nv-run` and `nv-run-gm` enable MangoHud automatically; in Gaming Mode they leave it to Steam's own overlay to avoid two overlays.

### bash-shell

CachyOS uses fish as its default shell. This module goes back to bash, like SteamOS, so that the prompt of [`steamos-look`](#steamos-look) applies. The setup:

1. Creates `~/.bashrc` and `~/.bash_profile` from `/etc/skel` if they are missing.
2. Asks to make bash your login shell (`chsh`). It takes effect the next time you log in.
3. Asks to remove `fish` and its CachyOS add-ons (`cachyos-fish-config`, `fish-autopair`, `fish-pure-prompt`, `fisher`). fish is kept if it is still the login shell of any account, because that account could no longer log in.

`~/.config/fish` is left in place: move any `PATH` entries or aliases you added there to `~/.bashrc`. Tools that came with the fish configuration, such as `bat` and `eza`, also stay installed, but pacman now sees them as orphans. To keep them when you clean up orphans, run `sudo pacman -D --asexplicit bat eza`.

To undo it: `sudo pacman -S cachyos-fish-config`, then `chsh -s /usr/bin/fish`.

### steamos-look

Makes CachyOS present itself as SteamOS:

* **System Settings > About this System** shows *SteamOS (Rolling)* with the SteamOS logo (`~/.config/kcm-about-distrorc`, `~/.local/share/icons/steamos.png`).
* **fastfetch** shows the SteamOS logo and name (`~/.config/fastfetch/config.jsonc`).
* **App launcher icon:** the Steam Deck logo (`~/.local/share/icons/distributor-logo-steamdeck.svg`). The setup sets it on every Kickoff/Kicker launcher of the running Plasma session. If Plasma is not running, set it by hand: right-click the launcher > **Configure Application Launcher...** > **Icon**.
* **Bash prompt** in the SteamOS colors (`~/.config/cachyos-optimus/bashrc.sh`). The setup adds one line to your `~/.bashrc` to load it, and leaves the rest of the file alone. It only applies to bash: install [`bash-shell`](#bash-shell) too if you still use fish, the CachyOS default.

### tokamak

[Tokamak](https://tokam.ac/) is an experimental redesign of KDE Plasma by Niccolò Venerandi. This module makes it the default desktop, both for the automatic login and for Steam's **Switch to Desktop** in Gaming Mode. Normal Plasma stays installed.

Tokamak itself comes from the [testing packages of CachyOS](https://archive.cachyos.org/tokamak/), which install it in `/opt/tokamak`, next to normal Plasma. The setup offers to install the latest version of `tokamak-qt`, `tokamak-desktop` and `tokamak-applications` (Dolphin, Konsole, Kate, Gwenview, Okular). The other packages (`tokamak-studio`, `tokamak-office`, `tokamak-merkuro`) are optional: install them by hand with `sudo pacman -U <address of the package>`.

These packages are not in a repository, so `pacman -Syu` does not update them. Run `./setup.sh tokamak` again to check for a new version.

<details>
<summary>Switching from tokamak-session</summary>

Earlier versions of this module used [tokamak-session](https://github.com/o-abuawad/tokamak-session), a third-party installer that also uses `/opt/tokamak`. Its files must be removed first, or pacman stops because of conflicts:

1. Run `sudo bash modules/tokamak/undo.sh` and log out, to get back to normal Plasma.
2. Run `./uninstall.sh` in the folder of tokamak-session.
3. Run `./setup.sh tokamak`, answer yes to installing Tokamak, and log out.

</details>

The module installs:

* `/usr/local/bin/tokamak-or-plasma`, the session that logs you in. It starts normal Plasma instead if Tokamak is missing, doesn't match the system's libraries (which can happen after a system update) or ends within 15 seconds of login.
* `/usr/share/wayland-sessions/tokamak-default.desktop`, its entry on the login screen.
* `/etc/pacman.d/hooks/tokamak-default.hook`, which runs `/usr/local/bin/tokamak-default-patch` after every update of `gamescope-session-cachyos`. That package owns `/usr/bin/steamos-session-select`, the script behind **Switch to Desktop**, so updates set it back to Plasma.

If you land in normal Plasma, see why with:
```bash
tokamak-or-plasma --check
journalctl -b -t tokamak-or-plasma
```
A newer Tokamak package fixes a mismatch with the system's libraries, once there is a build for them.

**Settings** (the setup asks). The session of the CachyOS package keeps its settings in `~/.config/tokamak`. This applies to every app you open in it, so the panel is reset and browsers and other apps start without your profile. The setup makes `~/.config/tokamak` a link to `~/.config`, so Tokamak uses your normal settings. Keep in mind that:

* Changes to the theme and the panel apply to normal Plasma too. To keep the two separate, answer no.
* The link must be created from normal Plasma. In a running Tokamak session, its panel would overwrite your settings when it closes.
* To remove the link, run `rm ~/.config/tokamak`. **Never use `rm -r` with a slash at the end**: it could delete the contents of `~/.config`.

**Launcher.** A panel from normal Plasma keeps its launcher. To use Tokamak's own one, right-click the launcher > **Show Alternatives...** > **Schede**. Normal Plasma doesn't have this widget, so if you log in there, the launcher is missing from the panel.

**Wallpapers** (optional, the setup asks). The CachyOS package only includes *Glass Tokamak*. This repository has the other four from the Tokamak ISO, *Glass Blue*, *Glass Dawn*, *Glass Green* and *Glass Red*, each with a light and a dark version. The setup copies them to `~/.local/share/wallpapers`, and then you can pick them in the desktop's wallpaper settings. To copy only the wallpapers, run `bash modules/tokamak/wallpapers.sh`. They are part of Tokamak, by Niccolò Venerandi.

**Taskbar icons** (optional, the setup asks). Tokamak fades the icons of minimized apps to 55% and has no setting for it. It only does so when the Plasma theme has the `panel-*-active-tab` graphics in `widgets/tabbar`, and themes without that file, such as Vapor and Breeze Dark/Light, get it from Tokamak's default theme. The setup copies these themes to `~/.local/share/plasma/desktoptheme/` and adds:

* `widgets/tabbar.svgz` from the stock Plasma theme, which doesn't have those graphics, so the icons stay opaque.
* `widgets/tasks.svgz`, made from [`modules/tokamak/taskbar/tasks.svg`](modules/tokamak/taskbar/tasks.svg), which draws the short bars below open and minimized apps, because Tokamak's own ones are turned off together with the fading.

Tokamak's own theme (Union) only needs the first file. The bars are made for a panel at the bottom with icons only, and a group of windows gets a single bar. Normal Plasma uses the same copies, so it shows the bars too.

**Focused app and open popups** (optional, the setup asks). Tokamak's theme (Union) fills the focused app, and the launcher, search and other panel buttons with an open popup, with the accent color. The setup copies Tokamak's style to `~/.local/share/union/styles/tokamak/` and adds [`modules/tokamak/taskbar/taskbar.css`](modules/tokamak/taskbar/taskbar.css), which shows them with a light tint and a line at the bottom instead, as Vapor does.

Run `./setup.sh tokamak` again after updating Tokamak, or the Vapor and Breeze themes: the copies in your home folder hide the new versions. To undo both changes to the taskbar:
```bash
rm -r ~/.local/share/plasma/desktoptheme/{Vapor,breeze-dark,breeze-light,union}
rm -r ~/.local/share/union/styles/tokamak
systemctl --user restart plasma-plasmashell.service
```

To make normal Plasma the default again, run `sudo bash modules/tokamak/undo.sh`. To remove Tokamak as well, log out first, so that it is not running, and then run `sudo pacman -Rs tokamak-applications tokamak-desktop tokamak-qt`.

### startup-movie

Uses the boot intro of the Steam Machine as the startup movie of Big Picture and Gaming Mode. The module copies `Steam Machine.webm` (and its thumbnail) to `~/.local/share/Steam/config/uioverrides/movies/`, then selects it in Steam's `config.vdf` (`InstallConfigStore > Customization > StartupMovie`), changing nothing else in that file.

Steam rewrites `config.vdf` when it exits, so the setup offers to close Steam first if it is running. If Steam has never been started, start it once and run `./setup.sh startup-movie` again. To go back to the default movie, pick another one in Steam's **Settings > Customization > Startup Movie**.

### autostart

Hides the autostart entries of Steam and of the Arch-Update tray icon (`~/.config/autostart/*.desktop` with `Hidden=true`), so they don't start with Desktop Mode. Gaming Mode starts Steam on its own. To restore either one, delete its file from `~/.config/autostart/`.

### audio-quantum

On this laptop (i7-12700H, Intel SOF audio driver), audio can hitch or stutter every now and then, on the speakers and on Bluetooth headphones alike, while the logs show no error.

PipeWire runs every output at the smallest buffer ("quantum") that any playing app asks for, and the default minimum is only 256 samples. As soon as one app requests low latency (a browser, an Electron app, a game, or a capture card's sound passthrough), every output drops to 5–10 ms buffers, which this hardware does not keep up with. Raising the minimum to 1024 samples (about 21 ms) fixes it. The same fix is reported for this CPU in [Bazzite issue #4283](https://github.com/ublue-os/bazzite/issues/4283).

The module installs `~/.config/pipewire/pipewire.conf.d/99-min-quantum.conf` and offers to restart PipeWire. To check that it applied (it should show `1024`):
```bash
pw-metadata -n settings | grep min-quantum
```

> **Note:** To try the fix without installing anything, run `pw-metadata -n settings 0 clock.min-quantum 1024`. It lasts until PipeWire restarts. The trade-off is about 21 ms of minimum audio latency, which is not noticeable for media and games.

### capture-audio

When using an HDMI capture card to play a console on the laptop, Linux can detect the card as an audio input but deliver **silence**. On the UGREEN 15390, the ALSA capture switch `Digital In` is off by default (Windows enables it automatically).

The module runs [`modules/capture-audio/setup-ugreen-audio.sh`](modules/capture-audio/setup-ugreen-audio.sh), which installs a udev rule that turns the capture switch on every time the card is plugged in. If the card is already connected, it is enabled right away. If an application was already using the card, restart it.

> **Note:** For a different capture card, run `arecord -l` to find its ALSA id (the name after `card N:`) and `amixer -c N` to list its capture controls, then edit `CARD_ID` and `CONTROL` at the top of the script before running the setup.

### hotspot

If Docker is installed, its `DOCKER-USER` iptables chain and its default `FORWARD` policy can silently block the devices connected to your Wi-Fi hotspot (phone, tablet, console...): they connect to the hotspot but get no internet access.

The module installs a NetworkManager dispatcher script (`/etc/NetworkManager/dispatcher.d/90-hotspot`) that, every time the Wi-Fi interface comes up, adds the missing forwarding rules to `DOCKER-USER` and sets the TTL/hop limit of outgoing traffic to `64` (which also avoids tethering detection by some carriers). The setup detects the Wi-Fi and the upstream interface and asks you to confirm them. To apply it, turn the hotspot off and on again.

To verify that the rules were applied:
```bash
sudo iptables -S DOCKER-USER
sudo nft list table inet ttlfix
```

### no-hibernate

On systems with hybrid graphics, hibernation usually does not work reliably on Linux: when resuming, the NVIDIA driver often fails to restore its state and the system comes back to a black screen or a freeze, even though the image was written to swap correctly. Since it is effectively broken anyway, it is best to disable it, so it no longer shows up in the App Launcher, the lock screen or the power menu.

The module installs `/etc/systemd/sleep.conf.d/no-hibernate.conf`, which disables hibernation, hybrid sleep and suspend-then-hibernate, while leaving the normal **suspend to RAM** available. After a reboot, verify it with:
```bash
systemd-analyze cat-config systemd/sleep.conf | grep -E 'Allow(Hibernation|HybridSleep|SuspendThenHibernate)'
busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanHibernate
```
The first command must show `=no` for all three options, and the second one must answer `s "na"` (hibernation unavailable). To undo it, delete `/etc/systemd/sleep.conf.d/no-hibernate.conf` and reboot.

### strata

Runs the web interface of [Strata](https://github.com/Niko1221/Strata) (a local inference engine for large MoE models) as a systemd user service, without its laggy AppImage window. The setup installs the scripts and the service, offers to download the latest release and enables the service. See the [Strata guide](modules/strata/README.md) for backups, model settings, updates and troubleshooting.

## Repository layout

```
setup.sh                 Interactive installer
modules/<name>/
  home/...               Copied to ~/...
  root/...               Copied to /... (as root)
  (other files)          Used by that module's step in setup.sh
games/                   Per-game launch options and guides
```

Each module folder mirrors the paths where its files are installed, so you can see at a glance where everything goes, and copy a single file by hand if you prefer. Text files may contain `@PLACEHOLDERS@` (e.g. `@HOME@`, `@NVIDIA_PCI@`, `@WIFI_IF@`) that `setup.sh` fills in at install time: if you copy a file by hand, replace them yourself.

To add a module: create `modules/<name>/` with its `home/` and/or `root/` files, then add the name to `MODULES` and `DESC` in `setup.sh`, plus a `mod_<name>` function (with `-` written as `_`) that calls `install_tree <name>` and runs any extra steps.
