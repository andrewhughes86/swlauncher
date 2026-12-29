#!/bin/sh
# Build dist/swlauncher_VERSION_amd64.deb and dist/swlauncher-VERSION-linux-x86_64.tar.gz.
# BIN names a finished release binary; without it, cargo builds one.
set -eu
cd "$(dirname "$0")/.."
version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
[ -n "${BIN:-}" ] || { cargo build --release --locked; BIN=target/release/swlauncher; }
rm -rf dist
name=swlauncher-$version-linux-x86_64
mkdir -p "dist/$name" dist/deb/DEBIAN

root=dist/deb
install -Dm755 "$BIN" "$root/usr/bin/swlauncher"
install -Dm644 assets/swlauncher.svg "$root/usr/share/icons/hicolor/scalable/apps/swlauncher.svg"
install -Dm644 packaging/setup.desktop "$root/usr/share/applications/io.github.swlauncher.Setup.desktop"
install -Dm644 packaging/apparmor "$root/etc/apparmor.d/swlauncher"
install -Dm644 README.md "$root/usr/share/doc/swlauncher/README.md"
install -Dm644 packaging/copyright "$root/usr/share/doc/swlauncher/copyright"
install -m755 packaging/postinst "$root/DEBIAN/postinst"
echo /etc/apparmor.d/swlauncher > "$root/DEBIAN/conffiles"
sed -e "s/@VERSION@/$version/" -e "s/@SIZE@/$(du -sk "$root/usr" | cut -f1)/" packaging/control > "$root/DEBIAN/control"
dpkg-deb --root-owner-group --build "$root" "dist/swlauncher_${version}_amd64.deb" >/dev/null

install -m755 "$BIN" "dist/$name/swlauncher"
cp README.md LICENSE "dist/$name/"
cp wine/COPYING.LIB "dist/$name/COPYING.LIB"
tar -C dist --owner=0 --group=0 -czf "dist/$name.tar.gz" "$name"
rm -rf "$root" "dist/$name"
(cd dist && sha256sum -- * > SHA256SUMS && cat SHA256SUMS)
