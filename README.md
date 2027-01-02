# swlauncher

Install and run **SOLIDWORKS for Makers** on **Linux** and on a **Mac**. A setup window takes you through it
step by step, with notes at the places where people get stuck and a live log. After that, SOLIDWORKS opens
from its own icon.

You need your own Makers subscription. No SOLIDWORKS files are included, and nothing here touches licensing or
reads your password: you sign in on Dassault's own pages. Not affiliated with Dassault Systèmes.

## Download

| Your computer | Download |
| --- | --- |
| **Linux:** Ubuntu 24.04, Pop!_OS 24.04, Debian 13 or later | [swlauncher_amd64.deb](https://github.com/andrewhughes86/swlauncher/releases/latest/download/swlauncher_amd64.deb) |
| **Linux:** other distributions | [swlauncher-linux-x86_64.tar.gz](https://github.com/andrewhughes86/swlauncher/releases/latest/download/swlauncher-linux-x86_64.tar.gz) |
| **Mac:** Apple Silicon (M1 or later), macOS 15 or later | [One line in Terminal](#mac) |

| | Linux | Mac |
| --- | --- | --- |
| Free disk space | 120 GB | 80 GB |
| Memory | 16 GB; small parts work with 8 GB | 16 GB recommended |
| Browser | Built in | [Firefox](https://www.mozilla.org/firefox/) |
| Tested with SOLIDWORKS 2027 (R2027x HF0.8) on | Pop!_OS 24.04 with COSMIC, Intel graphics | MacBook Pro M3, macOS 15.7 |

This is young software running a Windows program on systems it was never made for. Keep copies of files that matter.

## Linux

Download the `.deb`, then in the folder it is in:

```bash
sudo apt install ./swlauncher_amd64.deb
```

Open **SOLIDWORKS Setup** from the app menu and click **Start setup**. You sign in and download the 27 GB
installer inside that window. Every step checks whether it is already done, so you can stop and continue at any time.

Afterwards, click **SOLIDWORKS** on the desktop or in the app menu.

For the `.tar.gz`, unpack it somewhere permanent and run `./swlauncher`. It needs GTK 4.14, libadwaita 1.5,
WebKitGTK 6.0, Python 3, curl and 7z.

## Mac

Install Firefox, open **Terminal**, and paste:

```bash
curl -fsSL https://raw.githubusercontent.com/andrewhughes86/swlauncher/main/mac/install.sh -o /tmp/swl.sh && bash /tmp/swl.sh
```

It downloads **SOLIDWORKS Setup** and opens it. Click **Start** and follow the steps:

1. Sign in with the Firefox window it opens, and download the 3DEXPERIENCE Launcher.
2. Wait while it prepares Wine (20 to 40 minutes). macOS may ask for your password, to install build tools.
3. In Firefox, click **Install** next to SOLIDWORKS Design. Leave Dassault's installer open until it says it is finished.

Afterwards, open **SolidWorks** from the Applications folder in your home folder. For the Dock, drag it from
there: the icon that appears in the Dock while SOLIDWORKS runs cannot start it later.

**Trackpad:** SOLIDWORKS Setup has a speed setting for zooming with two fingers. It works while SOLIDWORKS is open.

**Versions:** the line above lists the installed and the new version before it changes anything. SOLIDWORKS Setup
shows its version at the bottom left; on Linux it is in the title bar.

**To update:** quit SOLIDWORKS and click **Check for updates** in SOLIDWORKS Setup. It downloads the new version, closes,
opens again and adds the new fixes. Versions before 0.6.1 do not have that button: paste the same line again instead.
SOLIDWORKS is not installed again, and your files and settings stay as they are.

The app has no paid Apple signature. If you download
[SOLIDWORKS-Setup-mac.zip](https://github.com/andrewhughes86/swlauncher/releases/latest/download/SOLIDWORKS-Setup-mac.zip)
in a browser instead, allow it under System Settings > Privacy & Security > **Open Anyway**.

## If something goes wrong

- **"License error 20":** the wrong edition is installed. In Dassault's installer choose **XWB, 3DEXPERIENCE
  SOLIDWORKS Professional**. That is what a Makers licence covers.
- **It looks frozen:** the line above the log says whether something is working and how long it has been quiet.
  "Toolbox Updates" alone can stand still for 5 minutes.
- **SOLIDWORKS does not open:** restart the computer, click the icon once and give it two minutes. A sign-in
  window can hide behind other windows.
- **Mac: SOLIDWORKS hangs, or does not open again after you close it:** click **Force Quit SOLIDWORKS** in SOLIDWORKS
  Setup. Unsaved changes are lost. If it was still open, Dassault can refuse the licence for up to 20 minutes.
- **Mac: something goes wrong inside SOLIDWORKS:** quit it, click **Record a problem** in SOLIDWORKS Setup, repeat what goes
  wrong, then click **It went wrong**. The recording goes to a secret gist of your own GitHub account if `gh` is signed in, and
  otherwise to a folder. Anyone with the link can read a secret gist.
- **Anything else:** open an [issue](https://github.com/andrewhughes86/swlauncher/issues). On a Mac, **Make a
  report** in SOLIDWORKS Setup collects the logs. Reports leave out the names, emails and sign-in details they
  recognise, but issues are public, so read yours first.

## Known limits

- **Versions.** R2027x is what has been installed and started. R2026x is untested here.
- **Not tested:** long sessions, large assemblies, Intel Macs, NVIDIA and AMD graphics, and Linux distributions other than Pop!_OS 24.04.
- **Mac: future macOS versions.** SOLIDWORKS is made for Intel processors and needs Apple's Rosetta, which Apple is
  expected to phase out.
- **Linux: docks.** Proton gives all its windows the ID `steam_app_default`. The menu entry claims it, so other
  programs run through UMU without their own ID show the SOLIDWORKS icon too.
- **Linux: COSMIC** tiles every popup by default. swlauncher adds a floating rule for Proton windows, unless you
  already have rules of your own.
- **Linux: NVIDIA laptops.** Set `__NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia` yourself to use the NVIDIA GPU.
- **Linux: no speed-up add-in.** SM4L also injects a DLL that speeds up rebuilds and supports the SpaceMouse. That has not been ported.

## Remove

Copy out any files you saved inside the Windows drive first.

**Linux:** close SOLIDWORKS and run `swlauncher stop`. Delete `~/.local/share/swlauncher`, the SOLIDWORKS icon on
your desktop, `~/.local/share/applications/io.github.swlauncher.*` and `~/.config/systemd/user/swlauncher-*`. Then
`sudo apt remove swlauncher`.

**Mac:** close SOLIDWORKS and paste `zsh ~/SolidWorksMakerMac/scripts/uninstall.sh ~/SolidWorksMakerMac` in Terminal.
It moves SOLIDWORKS and its disk image to the Trash. Then delete **SOLIDWORKS Setup** from the Applications folder in
your home folder.

## For developers

| Folder | What it is |
| --- | --- |
| `src/`, `win/` | The Linux program and its small Windows helpers, in Rust |
| `mac/` | The Mac app in Swift, and the script it runs |
| `wine/` | The three patched Wine files for Linux, with their [source and build script](wine/README.md) |
| `packaging/` | The Linux package |
| [docs/linux-fixes.md](docs/linux-fixes.md) | What had to be fixed on Linux, terminal commands and logs |

**Linux:**

```bash
sudo apt install libgtk-4-dev libadwaita-1-dev libwebkitgtk-6.0-dev p7zip-full curl python3
cargo test && cargo install --path .
```

**Mac:** `mac/build.sh` needs Apple's Command Line Tools and writes `dist-mac/`.

GitHub tests every push to `main` on both systems. To release, change the version in `Cargo.toml` and
`mac/install.sh`; the release is made once the tests pass.

## Credits and licence

- [SM4L](https://github.com/nomadsgalaxy/SM4L) by Anthony Dragone found the fixes that make SOLIDWORKS run under
  Wine on Linux. The Linux version is a Rust take on it.
- [solidworks-maker-mac](https://github.com/lazy-jubei/solidworks-maker-mac) by lazy-jubei does the installation on
  the Mac. SOLIDWORKS Setup downloads a fixed, checked version of it (v0.5.22, LGPL-2.1-or-later) and runs it with Firefox.
  It adds four patches to Wine: SOLIDWORKS does not keep the processor busy while idle, File > Open works, the trackpad is calmer, and panels of add-ins scroll without stripes.
- [Wine](https://www.winehq.org), [Proton](https://github.com/ValveSoftware/Proton) and
  [UMU](https://github.com/Open-Wine-Components/umu-launcher) run the Windows programs.

GPL-3.0, see [LICENSE](LICENSE). The three Wine files in `wine/` are LGPL-2.1-or-later. Not affiliated with Dassault
Systèmes, Apple, Microsoft or Valve.
