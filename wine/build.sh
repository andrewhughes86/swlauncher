#!/bin/sh
# Rebuild ntdll.dll, wininet.dll and comdlg32.dll from source: wine/build.sh WORKDIR
# Needs: git curl gcc make perl python3 autoconf bison flex gcc-mingw-w64-x86-64
set -eu
COMMIT=b8fdff8e1f855b5276ec4ddca0f31b2792554322   # the Wine inside UMU-Proton-10.0-4
VULKAN=https://raw.githubusercontent.com/KhronosGroup/Vulkan-Docs/v1.4.318/xml
here=$(cd "$(dirname "$0")" && pwd)
work=${1:?usage: wine/build.sh WORKDIR}
mkdir -p "$work"
cd "$work"

if [ ! -d wine-src ]; then
    git init -q src.partial
    git -C src.partial fetch -q --depth 1 https://github.com/ValveSoftware/wine.git "$COMMIT"
    git -C src.partial checkout -q FETCH_HEAD
    git -C src.partial apply "$here/hf59-compat.patch" "$here/open-file.patch"
    mv src.partial wine-src
fi
cd wine-src
# Files that Proton generates while it builds.
(cd dlls/winevulkan && curl -fsSLO "$VULKAN/vk.xml" && curl -fsSLO "$VULKAN/video.xml" && ./make_vulkan -x vk.xml -X video.xml)
perl tools/make_specfiles
perl tools/make_requests
autoreconf -fi
cd ..

# The folder names end up inside the files, so keep them.
# Only three Windows files are wanted, so every Unix library stays out.
mkdir -p wine-build
cd wine-build
../wine-src/configure -q --enable-win64 --enable-archs=x86_64 --disable-tests --without-x --without-freetype \
    --without-wayland --without-opengl --without-vulkan --without-gstreamer --without-alsa --without-pulse \
    --without-cups --without-dbus --without-gnutls --without-sane --without-usb --without-v4l2 --without-udev \
    --without-sdl --without-krb5 --without-gssapi --without-netapi --without-pcap --without-capi --without-oss \
    --without-fontconfig --without-gphoto --without-inotify --without-unwind --without-opencl \
    --without-coreaudio CFLAGS=-O2 CROSSCFLAGS=-O2
make -j"${JOBS:-$(nproc)}" dlls/ntdll/x86_64-windows/ntdll.dll dlls/wininet/x86_64-windows/wininet.dll \
    dlls/comdlg32/x86_64-windows/comdlg32.dll
ls -l "$PWD"/dlls/ntdll/x86_64-windows/ntdll.dll "$PWD"/dlls/wininet/x86_64-windows/wininet.dll \
    "$PWD"/dlls/comdlg32/x86_64-windows/comdlg32.dll
