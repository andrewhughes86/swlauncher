# Three patched Wine files

`ntdll.dll`, `wininet.dll` and `comdlg32.dll` replace the ones in UMU-Proton-10.0-4. The 3DEXPERIENCE platform from R2026x HF5.9
on looks for `LdrpHandleTlsData` and `InternetSetCookieEx2` when you sign in, and stock Wine has neither.
With the stock `comdlg32.dll`, File > Open in SOLIDWORKS says "Invalid parameter." and the file does not open.
swlauncher carries the files and installs them after it unpacks Proton, once it has checked that it is
replacing exactly the files they were made for.

- Source: [ValveSoftware/wine](https://github.com/ValveSoftware/wine) at `b8fdff8e1f855b5276ec4ddca0f31b2792554322`,
  plus [hf59-compat.patch](hf59-compat.patch) from [SM4L](https://github.com/nomadsgalaxy/SM4L), unchanged,
  and [open-file.patch](open-file.patch) from this project.
- Build: `wine/build.sh WORKDIR`. With Ubuntu 24.04's MinGW GCC 13-win32, a rebuild differs from the files here in four
  bytes each: the build time and the checksum that covers it.
- Licence: LGPL-2.1-or-later, as Wine. See [COPYING.LIB](COPYING.LIB).
- The patch also changes `shell32`. swlauncher does not use that part.
