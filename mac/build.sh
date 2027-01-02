#!/bin/bash
# Builds dist-mac/SOLIDWORKS-Setup-mac.zip. Needs a Mac with Xcode or the Command Line Tools.
set -eu
cd "$(dirname "$0")"
out=../dist-mac
app="$out/SOLIDWORKS Setup.app" # its old name: see OLD_SETUP in install.sh
version="$(sed -n 's/^version = "\(.*\)"/\1/p' ../Cargo.toml | head -1)"
grep -qx "VERSION=$version" install.sh || { echo 'Cargo.toml and mac/install.sh name different versions'; exit 1; }
# A version between two releases, for one Mac: see CHANNEL in install.sh.
[ -z "${SWL_TEST_VERSION:-}" ] || version="$SWL_TEST_VERSION"
rm -rf "$out"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$out/icon.iconset"
swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos15.0 -o "$app/Contents/MacOS/setup" Setup.swift
cp install.sh ../LICENSE "$app/Contents/Resources/"
cp -R problem "$app/Contents/Resources/"
for size in 16 32 128 256 512; do
    sips -z $size $size icon.png --out "$out/icon.iconset/icon_${size}x$size.png" > /dev/null
    sips -z $((size * 2)) $((size * 2)) icon.png --out "$out/icon.iconset/icon_${size}x$size@2x.png" > /dev/null
done
iconutil -c icns -o "$app/Contents/Resources/icon.icns" "$out/icon.iconset"
rm -r "$out/icon.iconset"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>setup</string>
  <key>CFBundleIdentifier</key><string>io.github.swlauncher.Setup</string>
  <key>CFBundleName</key><string>SWLauncher</string>
  <key>CFBundleIconFile</key><string>icon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSDownloadsFolderUsageDescription</key><string>To find the 3DEXPERIENCE Launcher you downloaded.</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
(cd "$out" && ditto -ck --keepParent 'SOLIDWORKS Setup.app' SOLIDWORKS-Setup-mac.zip)
