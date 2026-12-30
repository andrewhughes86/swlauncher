# The Linux version

## What the fixes are

| Problem | Fix | Where |
| --- | --- | --- |
| Installer wrongly demands IE10 | One branch changed in a separate copy of `setup.exe`, after a hash check | `src/patches.rs` |
| Dictionary compile fails: ntdll lacks `RtlIsNameInExpression` | `swcompat.dll` supplies it and forwards the rest to KERNEL32 | `win/swcompat.rs` |
| Sign-in needs `LdrpHandleTlsData` and `InternetSetCookieEx2`, which stock Wine lacks | Patched `ntdll.dll` and `wininet.dll`, installed after a hash check | `wine/` |
| File > Open says "Invalid parameter." and the file does not open: Wine reports the first file type too late | `comdlg32.dll` with the order changed | `wine/` |
| CAD MSI cannot unzip Spatial InterOp | Unzipped with CRC checks, then that MSI action is disabled in a copy | `win/cad_msi.rs` |
| CAD crashes at startup in comctl32 | Null check added to the prefix's copy, after a hash check | `src/patches.rs` |
| CAD starts but shows no window | Launcher service marked interactive | `src/setup.rs` |
| Black viewport, missing labels, blank sign-in, 3MF crash | Registry settings and Microsoft's msxml6 | `src/setup.rs` |
| Website hides the app on Linux | Firefox profile that identifies as Windows, checked before use | `src/browser.rs` |

Originals are kept beside every patched file.

## Terminal

```bash
swlauncher doctor      # checks this computer
swlauncher setup       # the setup steps, without the window
swlauncher run         # starts SOLIDWORKS
swlauncher stop        # stops the launcher and everything else in the prefix
```

`cargo install --path . --no-default-features` builds without the windows.

## Files and logs

Everything lives in `~/.local/share/swlauncher` (or `$SWLAUNCHER_HOME`), including your sign-in cookies. The log in
the windows, and the `setup-*` and `launch-*` files in `logs/`, have sign-in details removed. The logs of Proton
itself in `logs/run-*` do not, so do not share those unread.
