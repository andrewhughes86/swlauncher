#!/bin/zsh
# Runs on a GitHub Mac after the kit's setup.sh: scroll-test.c and open-test.c in the patched Wine, then in a Wine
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

open_file() { # open_file NAME WANTED: once with Wine's window, once with a stand-in for the macOS panel
    local mode line
    for mode in window panel; do
        if [[ $mode == panel ]]; then export WINE_MAC_FILE_DIALOG_HELPER="$work/panel"; else unset WINE_MAC_FILE_DIALOG_HELPER; fi
        wine "$work/open-test.exe" 'C:\parts' OPEN330SL.SLDPRT $mode > "$work/out" 2> "$work/err" || true
        wineserver -k || true; wineserver -w
        line="$(tr -d '\r' < "$work/out")"
        print "$1, $mode: $line"
        [[ "$line" == "$2 "* ]] || { tail -20 "$work/err"; fail "opening a file: expected $2"; }
    done
    unset WINE_MAC_FILE_DIALOG_HELPER
}
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -Wall -o "$work/open-test.exe" "$here/open-test.c" -lole32 -luuid -lshell32 -luser32
parts="$WINEPREFIX/drive_c/parts"
mkdir -p "$parts"; print x > "$parts/OPEN330SL.SLDPRT"
# What the kit's panel answers: type, number of controls, folder, file.
printf '#!/bin/bash\nsleep 1\nprintf "0\\0000\\0%%s\\0%%s\\0" "%s" "%s/OPEN330SL.SLDPRT" > "$1"\n' "$parts" "$parts" > "$work/panel"
chmod +x "$work/panel"

[[ -f "$ROOT/.swlauncher-fixes-3" ]] || fail 'no marker after setup'
try 'new install'
(( net == 0 )) || fail 'panels still show stripes'
open_file 'new install' 'error=0 opened=1'

for part in scroll trackpad open; do
    patch -R -d "$SW_BUILD_DIR/src-wine-$WINE_VERSION" -p1 -s < "$ROOT/scripts/patches/swlauncher-$part.patch"
done
sed -i '' '/swlauncher/d' "$ROOT/scripts/build-mac-gdi.sh"
rm "$ROOT/.swlauncher-fixes-3" "$ROOT"/scripts/patches/swlauncher-*.patch
"$ROOT/scripts/build-mac-gdi.sh"
try 'without the fix'
(( net > 0 )) || fail 'the fix is not what makes the difference'
open_file 'without the fix' 'error=1'

started=$SECONDS
SWL_MIN_FREE=1 /bin/bash "$here/install.sh" update
print "the update took $(( SECONDS - started )) seconds"
try 'updated'
(( net == 0 )) || fail 'panels still show stripes after the update'
open_file 'updated' 'error=0 opened=1'
SWL_MIN_FREE=1 /bin/bash "$here/install.sh" update | tee "$work/again" | grep 'up to date'
cat "$work/again"
version="$(sed -n 's/^VERSION=//p' "$here/install.sh")"
grep -qE "^Fixes for Wine +$version +$version$" "$work/again" || fail 'the versions are not listed'
