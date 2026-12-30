#!/bin/zsh
# Runs on a GitHub Mac after the kit's setup.sh: scroll-test.c in the patched Wine, then in a Wine
# without our patch, then after "install.sh update" has added it, as on a Mac with an older version.
set -eu
[[ "${GITHUB_ACTIONS:-}" == true ]] || { print 'This changes the installed Wine. It is only for GitHub runners.'; exit 1; }
here="${0:A:h}"
fail() { print "FAIL: $*"; exit 1; }
source ~/SolidWorksMakerMac/scripts/env.sh
work="$(mktemp -d /private/tmp/scroll.XXXXXX)"
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -Wall -o "$work/sldworks.exe" "$here/scroll-test.c" -lgdi32 -luser32

try() { # try NAME: sets net and other
    wine "$work/sldworks.exe" > "$work/out" 2> "$work/err" & local app=$!
    for _ in {1..90}; do kill -0 $app 2>/dev/null || break; sleep 1; done
    kill $app 2>/dev/null || true
    wineserver -k || true; wineserver -w
    local line="$(tr -d '\r' < "$work/out")"
    print "$1: $line"
    [[ "$line" =~ '^net=(-?[0-9]+) other=(-?[0-9]+)$' ]] || { tail -20 "$work/err"; fail 'the scroll test did not run'; }
    net=$match[1] other=$match[2]
    (( other > 0 )) || fail 'the test no longer sees the problem'
}

[[ -f "$ROOT/.swlauncher-fixes-2" ]] || fail 'no marker after setup'
try 'new install'
(( net == 0 )) || fail 'panels still show stripes'

for part in scroll trackpad; do
    patch -R -d "$SW_BUILD_DIR/src-wine-$WINE_VERSION" -p1 -s < "$ROOT/scripts/patches/swlauncher-$part.patch"
done
sed -i '' '/swlauncher/d' "$ROOT/scripts/build-mac-gdi.sh"
rm "$ROOT/.swlauncher-fixes-2" "$ROOT"/scripts/patches/swlauncher-*.patch
"$ROOT/scripts/build-mac-gdi.sh"
try 'without the fix'
(( net > 0 )) || fail 'the fix is not what makes the difference'

started=$SECONDS
SWL_MIN_FREE=1 /bin/bash "$here/install.sh" update
print "the update took $(( SECONDS - started )) seconds"
try 'updated'
(( net == 0 )) || fail 'panels still show stripes after the update'
SWL_MIN_FREE=1 /bin/bash "$here/install.sh" update | tee "$work/again" | grep 'up to date'
cat "$work/again"
version="$(sed -n 's/^VERSION=//p' "$here/install.sh")"
grep -qE "^Fixes for Wine +$version +$version$" "$work/again" || fail 'the versions are not listed'
