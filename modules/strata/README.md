# Strata on CachyOS: Web UI Without the AppImage Window

> **⚠️ Personal setup**
>
> Tested on an HP Omen laptop with an RTX 3080 Ti Laptop GPU (16 GB VRAM), 32 GB DDR5, KDE Plasma (Wayland) and the `nvidia-580xx` driver, with Strata 0.2.29. Later Strata releases may change how the app starts its server: see [Troubleshooting](#troubleshooting).

[Strata](https://github.com/Niko1221/Strata) is a local inference engine for large MoE models (here: Qwen4-35B-A3B). On Linux it ships as an AppImage whose window is very laggy on NVIDIA + Wayland. The interface itself is a web page served by a Node.js server bundled inside the AppImage, so this setup runs that server directly, without the window:

- the UI opens in any browser at `http://127.0.0.1:47831` and is perfectly smooth;
- the server runs as a systemd user service, so it starts at login and survives closing the browser;
- a script handles updates, since the AppImage's own updater no longer applies.

## Files in this module

| Path in `modules/strata/` | Install to | Purpose |
|---|---|---|
| `home/.local/bin/strata-web` | `~/.local/bin/strata-web` | Starts the bundled Node server with the same environment the AppImage uses |
| `home/.local/bin/strata-update` | `~/.local/bin/strata-update` | Downloads the latest release, extracts it, swaps it in and restarts the service |
| `home/.config/systemd/user/strata-web.service` | `~/.config/systemd/user/strata-web.service` | systemd user service for `strata-web` |

The app itself is extracted to `~/.local/opt/strata` (the previous version is kept in `~/.local/opt/strata.old`).

## Prerequisites

- NVIDIA driver **580 or newer** (`nvidia-580xx` works).
- `curl` and GNU `grep` (both present on a default CachyOS install).
- `~/.local/bin` in your `PATH` (it is by default on CachyOS).

## Step 1: Back up before reinstalling (optional, saves tens of GB of downloads)

Strata keeps its data outside the app folder. Before wiping the system, copy these somewhere safe and restore them afterwards to the same paths:

| Path | Contents |
|---|---|
| `~/.local/share/strata/` | Engines and downloaded model files (the desktop app's install folder) |
| `~/.strata/` | Chats and host state |
| Any custom model folder set in the app (e.g. `~/Documenti/Strata`) | Model packs stored outside the default folder |

## Step 2: Install the scripts and the service

From the repository root, run:

```bash
./setup.sh strata
```

It installs the scripts and the service, offers to download Strata (Step 3) and enables the service (Step 4), so you can skip to Step 5. To do it by hand instead, from `modules/strata/`:

```bash
mkdir -p ~/.local/bin ~/.local/opt ~/.config/systemd/user
cp home/.local/bin/strata-web home/.local/bin/strata-update ~/.local/bin/
chmod +x ~/.local/bin/strata-web ~/.local/bin/strata-update
cp home/.config/systemd/user/strata-web.service ~/.config/systemd/user/
systemctl --user daemon-reload
```

## Step 3: Download and extract Strata

`strata-update` also works as the installer: with nothing in `~/.local/opt/strata` it downloads the latest Linux AppImage from GitHub and extracts it there. The installed version is read from the bundle itself (`usr/lib/Strata/host/package.json`), so nothing is hardcoded.

```bash
strata-update
```

It ends by starting the service. If you see an error about the service at this point, run Step 4 and then start it manually.

## Step 4: Enable the service

```bash
systemctl --user enable --now strata-web
systemctl --user status strata-web
```

Then open `http://127.0.0.1:47831` in your browser.

> **Note:** Type the unit name on its own line. A pasted command that turns into something like `strata-webfuser` fails with *"Unit … does not exist"*.

Logs:

```bash
journalctl --user -u strata-web -f
```

## Step 5: First start in the web UI

1. **Engine:** on first start the UI offers the engine for your GPU with a **Download** button (or **I already have the file** if you restored a backup).
2. **Model:** download **Qwen4-35B-A3B** with the pack that fits your VRAM.

Settings that work well on a 16 GB card:

| Setting | Choice | Why |
|---|---|---|
| Pack | **Compact v3** (15.3 GB, ~95% reported next-word agreement with the original) | The pack Strata recommends for 16 GB cards. With a long context a small part of its experts may be streamed from RAM. v3 replaced the older 11.5 GB Compact (~89%) in Strata 0.2.30; if you still have the old file, the Models page offers the update. **Balanced v3** (24.9 GB, ~97%) is slightly closer to the original, but on 16 GB a large part of it must be streamed from RAM. |
| MTP draft | **On** | Speeds up generation without changing the output. |
| Loop | **Off** | Costs about a third of the speed, and the quality gains in public tests are small and inconsistent. |
| Context | **512K (int8)** | On a 16 GB card Strata keeps only the latest 32K tokens of the KV cache in VRAM and the rest in RAM, so a long context mostly costs RAM: about 5.2 GiB when 512K is full. int8 is the most precise of the compact formats; if RAM runs short, use `q4_0` (about 2.8 GiB) or a smaller window (256K). |

The server also exposes OpenAI- and Anthropic-compatible APIs on localhost for other clients.

## Updating

```bash
strata-update
```

It does nothing if you are already on the latest release. Otherwise it stops the service, moves the current version to `~/.local/opt/strata.old`, installs the new one and restarts the service. Models, engines and chats are not touched.

To roll back:

```bash
systemctl --user stop strata-web
rm -rf ~/.local/opt/strata && mv ~/.local/opt/strata.old ~/.local/opt/strata
systemctl --user start strata-web
```

## How `strata-web` works

The AppImage window starts `usr/lib/Strata/node/node usr/lib/Strata/host/server/index.mjs` with a set of `STRATA_*` environment variables. `strata-web` reproduces them, pointing at the extracted folder, with two differences:

- `STRATA_EXIT_WITH_PARENT=1` is **left out**: it is what kills the server when the window closes.
- `STRATA_SHUTDOWN_TOKEN` is regenerated randomly at every start, as the app does.
- `STRATA_APP_VERSION` is read from the bundle's `package.json` (the app uses it for update checks).

## Troubleshooting

**The service fails after an update.** A new release may expect a new `STRATA_*` variable. Run the new AppImage once, then, with its window open, compare its environment with `strata-web`:

```bash
PID=$(ss -ltnp | grep 47831 | grep -oP 'pid=\K[0-9]+' | head -1)
tr '\0' '\n' < /proc/$PID/environ | grep '^STRATA_'
ps -o args= -p $PID
```

Add any new variable to `~/.local/bin/strata-web` (and to this repository). Don't copy `STRATA_EXIT_WITH_PARENT`, and don't paste the shutdown token anywhere public. If it still fails, roll back (see above).

**Port 47831 already in use.** The AppImage window or a manual `strata-web` run is still open. Close it, then `systemctl --user restart strata-web`.

**`curl: (22) … error: 403` from `strata-update`.** The GitHub API allows only 60 unauthenticated requests per hour per IP. The script now falls back to the `releases/latest` page automatically; to keep using the API, run it as `GITHUB_TOKEN=<token> strata-update` (a fine-grained token with no extra permissions is enough).

**The release asset is not found.** `strata-update` looks for a file named `Strata-<version>-linux-x86_64.AppImage`. If the naming changes, adjust the `grep` pattern and the fallback URL in the script.

**Generation is slow, not the UI.** Check RAM and VRAM in the UI's Monitor or with `nvtop`. With 32 GB of RAM a larger pack (Balanced or Ultra) plus a big context can run out of free memory; try a smaller context or go back to Compact.
