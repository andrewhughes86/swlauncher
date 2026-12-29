# swlauncher

Install and run **SOLIDWORKS for Makers** on Linux, through UMU and a pinned Proton.

This is a Rust take on [SM4L](https://github.com/nomadsgalaxy/SM4L) by Anthony Dragone. SM4L's author
found the fixes that make SOLIDWORKS run under Wine; this project packages them as one program. You need
your own Makers licence and the vendor's installer. Neither is included, and nothing here touches
licensing or sign-in.

Not affiliated with Dassault Systèmes. Only try this with a subscription you own, and keep copies of
files that matter: this is young software running a Windows program that was never meant for Linux.

## Install

You need a 64-bit Intel or AMD computer, about 120 GB of free disk space, and preferably 16 GB of memory
(8 GB works for small parts). Tested on Pop!_OS 24.04 with COSMIC and Intel graphics.

**Ubuntu 24.04, Pop!_OS 24.04, Debian 13 and later:** download the `.deb` from the
[Releases](../../releases) page, then

```bash
sudo apt install ./swlauncher_*_amd64.deb
```

and open **SOLIDWORKS Setup** from the app menu.

**Other distributions:** unpack the `.tar.gz` and run `./swlauncher`. It needs GTK 4.14, libadwaita 1.5,
WebKitGTK 6.0, Python 3, curl and 7z. Put it somewhere permanent first, because the desktop icon points to it.

The **setup assistant** shows the steps on the left, notes about each step's known traps, your
3DEXPERIENCE site inside the window for the sign-in and the 27 GB download, and a live log. The line above
the log says whether something is working right now, and for how long it has been quiet. Every step checks
whether it is already done, so you can stop and continue at any time.

In the vendor's installer, choose **XWB, 3DEXPERIENCE SOLIDWORKS Professional**: that is what a Makers
licence covers. Another edition ends in "License error 20".

## Use

Click **SOLIDWORKS** on the desktop or in the app menu. A small window starts the services, signs in and
opens SOLIDWORKS, and closes itself. No browser and no Open button are involved: it starts the vendor's
launcher the way the vendor's own desktop shortcut does. If your session has expired, that launcher asks you
to sign in.

```bash
swlauncher run         # the same from a terminal
swlauncher stop        # stops the launcher and everything else in the prefix
```

Everything lives in `~/.local/share/swlauncher` (or `$SWLAUNCHER_HOME`), including your sign-in cookies.
The log in the windows, and the `setup-*` and `launch-*`
files in `logs/`, have sign-in details removed. Proton's own logs in `logs/run-*` do not, so don't share those unread.

## Known limits

- **Versions.** R2027x HF0.8 with SOLIDWORKS 2027 is what has been installed and started here. R2026x follows
  SM4L's findings and is untested in this program.
- **Not tested:** long sessions, large assemblies, NVIDIA and AMD graphics, and any distribution other than Pop!_OS 24.04.
- **Docks.** Proton gives all its windows the ID `steam_app_default`. The menu entry claims it, so SOLIDWORKS gets
  its name and icon. Other programs run through UMU without their own ID will show the same icon.
- **COSMIC** tiles every popup by default. swlauncher adds a floating rule for Proton windows, unless you
  already have rules of your own.
- **No CAD add-in.** SM4L injects a DLL that keeps PropertyManager section headers from disappearing, makes
  rebuilds about 2.6x faster, and supports the SpaceMouse. That has not been ported.
- **NVIDIA laptops.** SM4L picks the NVIDIA GPU on hybrid laptops. Here, set
  `__NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia` yourself.

## What the fixes are

| Problem | Fix | Where |
| --- | --- | --- |
| Installer wrongly demands IE10 | One branch changed in a separate copy of `setup.exe`, after a hash check | `src/patches.rs` |
| Dictionary compile fails: ntdll lacks `RtlIsNameInExpression` | `swcompat.dll` supplies it and forwards the rest to KERNEL32 | `win/swcompat.rs` |
| Sign-in needs `LdrpHandleTlsData` and `InternetSetCookieEx2`, which stock Wine lacks | Two patched Wine files, installed after a hash check | `wine/` |
| CAD MSI cannot unzip Spatial InterOp | Unzipped with CRC checks, then that MSI action is disabled in a copy | `win/cad_msi.rs` |
| CAD crashes at startup in comctl32 | Null check added to the prefix's copy, after a hash check | `src/patches.rs` |
| CAD starts but shows no window | Launcher service marked interactive | `src/setup.rs` |
| Black viewport, missing labels, blank sign-in, 3MF crash | Registry settings and Microsoft's msxml6 | `src/setup.rs` |
| Website hides the app on Linux | Firefox profile that identifies as Windows, checked before use | `src/browser.rs` |

Originals are kept beside every patched file.

## Remove

Close SOLIDWORKS, run `swlauncher stop`, copy out any files you saved inside the Windows drive
(`~/.local/share/swlauncher/prefix/drive_c`), then delete `~/.local/share/swlauncher`, the `SOLIDWORKS` icon on
your desktop, `~/.local/share/applications/io.github.swlauncher.*` and `~/.config/systemd/user/swlauncher-*`.
If you installed the package: `sudo apt remove swlauncher`.

## Build from source

```bash
sudo apt install libgtk-4-dev libadwaita-1-dev libwebkitgtk-6.0-dev p7zip-full curl python3
cargo install --path .
swlauncher
```

`cargo` adds the `x86_64-pc-windows-msvc` target from `rust-toolchain.toml`. It is used to build a few small
Windows helpers. No Windows SDK, clang or system Wine is needed.

Prefer a terminal? `cargo install --path . --no-default-features` builds without the windows, and
`swlauncher doctor`, `swlauncher setup` and `swlauncher run` do the same work there.

`cargo test` runs the tests. They need no vendor files. `packaging/build.sh` makes the release files, and
[wine/](wine/README.md) has the source and build script of the two patched Wine files.

## Licence

GPL-3.0, as SM4L is. The two Wine files are LGPL-2.1-or-later. See [LICENSE](LICENSE). Not affiliated with Dassault Systèmes, Microsoft or Valve.
