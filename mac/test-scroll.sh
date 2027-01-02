#!/bin/zsh
# Runs on a GitHub Mac after the kit's setup.sh: scroll-test.c and open-test.c in the patched Wine, then in a Wine
# without our patch, then after "install.sh update" has added it, as on a Mac with an older version.
# SWL_TESTS="scroll open network windows freeze nurbs relations focus" picks tests. SWL_QUICK=1 starts from a Wine without our patches (the "mac-quick"
# job keeps one), so it leaves out the new install.
set -eu
[[ "${GITHUB_ACTIONS:-}" == true ]] || { print 'This changes the installed Wine. It is only for GitHub runners.'; exit 1; }
here="${0:A:h}"
fail() { print "FAIL: $*"; exit 1; }
tests=(${=SWL_TESTS:-scroll open network windows freeze nurbs relations focus})
wants() { (( $tests[(Ie)$1] )); }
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
network() { # network NAME: sets adapters and empty
    wine "$work/network-test.exe" > "$work/out" 2> "$work/err" || true
    wineserver -k || true; wineserver -w
    local line="$(tr -d '\r' < "$work/out")"
    print "$1, network: $line"; tr -d '\r' < "$work/err" | sed 's/^/    /'
    [[ "$line" =~ '^adapters=([0-9]+) empty=([0-9]+)$' ]] || fail 'the network test did not run'
    adapters=$match[1] empty=$match[2]
}
windows() { # windows NAME: sets walk, wrong, lookup and message
    wine "$work/windows/sldworks.exe" > "$work/out" 2> "$work/err" & local app=$!
    for _ in {1..120}; do kill -0 $app 2>/dev/null || break; sleep 1; done
    kill $app 2>/dev/null || true
    wineserver -k || true; wineserver -w
    local line="$(tr -d '\r' < "$work/out")"
    print "$1, windows: $line"; tr -d '\r' < "$work/err" | grep -v ':fixme:' | tail -15 | sed 's/^/    /'
    [[ "$line" =~ '^walk=([0-9]+) wrong=([0-9]+) network=([0-9]+)$' ]] || fail 'the windows test did not run'
    walk=$match[1] wrong=$match[2] lookup=$match[3]
    (( wrong == 0 )) || fail 'wrong neighbours'
    # Messages to a window whose thread has hooks: hook-test.c.
    wine "$work/hooks/sldworks.exe" > "$work/out" 2> "$work/err" & app=$!
    for _ in {1..120}; do kill -0 $app 2>/dev/null || break; sleep 1; done
    kill $app 2>/dev/null || true
    wineserver -k || true; wineserver -w
    line="$(tr -d '\r' < "$work/out")"
    print "$1, hooks: $line"; tr -d '\r' < "$work/err" | grep -v ':fixme:' | tail -15 | sed 's/^/    /'
    [[ "$line" =~ '^message=([0-9]+) wrong=([0-9]+)$' ]] || fail 'the hooks test did not run'
    message=$match[1] wrong=$match[2]
    (( wrong == 0 )) || fail 'wrong hooks'
}
freeze() { # freeze NAME WANTED: eight threads that flush the write buffers at the same time
    wine "$work/flush-test.exe" < /dev/null > "$work/out" 2> "$work/err" & local app=$!
    for _ in {1..60}; do kill -0 $app 2>/dev/null || break; sleep 1; done
    kill -9 $app 2>/dev/null || true
    wineserver -k || true; wineserver -w
    local line="$(tr -d '\r' < "$work/out")"
    print "$1, freeze: ${line:-no answer}"
    [[ "$line" == ${~2} ]] || { tail -20 "$work/err"; fail "freezing: expected $2"; }
}
relations() { # relations NAME WANTED: clicks a button like those for sketch relations
    SW_BUTTON_CAPTURE_GUARD=1 wine "$work/relations/sldworks.exe" comctl32_v6.dll < /dev/null > "$work/out" 2> "$work/err" || true
    wineserver -k || true; wineserver -w
    local line="$(tr -d '\r' < "$work/out" | tail -n 1)"
    print "$1, relations: $line"
    [[ "$line" == "$2" ]] || { tail -20 "$work/err"; fail "relation buttons: expected $2"; }
}
focus() { # focus NAME WANTED: who has the keyboard when a browser page that is not shown wants it
    wine "$work/focus/sldworks.exe" < /dev/null > "$work/out" 2> "$work/err" & local app=$!
    for _ in {1..60}; do kill -0 $app 2>/dev/null || break; sleep 1; done
    kill -9 $app 2>/dev/null || true
    wineserver -k || true; wineserver -w
    local line="$(tr -d '\r' < "$work/out" | tail -n 1)"
    print "$1, focus: $line"
    [[ "$line" == "$2" ]] || { tail -20 "$work/err"; fail "the keyboard: expected $2"; }
}
nurbs() { # nurbs NAME [SECONDS SEED]: draws NURBS curves and surfaces through glu32.dll; sets drawn to its last line
    local name="$1"; shift
    wine "$work/nurbs-test.exe" glu32.dll "$@" < /dev/null > "$work/out" 2> "$work/err" & local app=$!
    for _ in {1..120}; do kill -0 $app 2>/dev/null || break; sleep 1; done
    kill -9 $app 2>/dev/null || true
    wineserver -k || true; wineserver -w
    print "$name, nurbs:"; tr -d '\r' < "$work/out" | sed 's/^/    /'
    drawn="$(tr -d '\r' < "$work/out" | tail -n 1)"
}
mkdir "$work/windows" "$work/hooks" "$work/relations" "$work/focus"
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -Wall -o "$work/focus/sldworks.exe" "$here/focus-test.c" -luser32
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -w -o "$work/relations/sldworks.exe" "$here/relation-test.c" -luser32
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -w -o "$work/nurbs-test.exe" "$here/nurbs-test.c" -lopengl32 -lgdi32 -luser32
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -Wall -o "$work/flush-test.exe" "$here/flush-test.c"
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -Wall -o "$work/hooks/sldworks.exe" "$here/hook-test.c" -luser32
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -Wall -o "$work/windows/sldworks.exe" "$here/window-test.c" -lole32 -luser32
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -Wall -o "$work/network-test.exe" "$here/network-test.c" -lole32 -loleaut32 -lwbemuuid
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -Wall -o "$work/open-test.exe" "$here/open-test.c" -lole32 -luuid -lshell32 -luser32
parts="$WINEPREFIX/drive_c/parts"
mkdir -p "$parts"; print x > "$parts/OPEN330SL.SLDPRT"
# What the kit's panel answers: type, number of controls, folder, file.
printf '#!/bin/bash\nsleep 1\nprintf "0\\0000\\0%%s\\0%%s\\0" "%s" "%s/OPEN330SL.SLDPRT" > "$1"\n' "$parts" "$parts" > "$work/panel"
chmod +x "$work/panel"

with_fixes() { # with_fixes NAME
    if wants scroll; then try "$1"; (( net == 0 )) || fail 'panels still show stripes'; fi
    if wants open; then open_file "$1" 'error=0 opened=1'; fi
    if wants network; then network "$1"; (( adapters > 0 && empty == 0 )) || fail 'an adapter with empty values, or none at all'; fi
    if wants windows; then windows "$1"; fi
    if wants freeze; then freeze "$1" 'threads=8 of 8 calls=* swlflush=1'; freeze "$1" 'threads=8 of 8 calls=* swlflush=1'; fi
    if wants focus; then focus "$1" 'hidden=1 edit=0 shown=0 closed=1'; fi
    if wants relations; then relations "$1" 'ok=1 relation=1 plain=1 push=1 elsewhere=0'; fi
    if wants nurbs; then
        nurbs "$1"; [[ "$drawn" == ('ALL PASSED'|'PASSED WITHOUT DRAWING') ]] || { tail -20 "$work/err"; fail 'NURBS curves and surfaces are not drawn'; }
        if [[ "$drawn" == 'ALL PASSED' ]]; then
            nurbs "$1, random shapes" 10 7; [[ "$drawn" == 'ALL PASSED' ]] || { tail -20 "$work/err"; fail 'random NURBS shapes'; }
        fi
    fi
}

if [[ "${SWL_QUICK:-0}" != 1 ]]; then
    [[ -f "$ROOT/.swlauncher-fixes-9" ]] || fail 'no marker after setup'
    with_fixes 'new install'
    for part in front scroll trackpad open network windows netlist glu32 relations focus; do
        patch -R -d "$SW_BUILD_DIR/src-wine-$WINE_VERSION" -p1 -s < "$ROOT/scripts/patches/swlauncher-$part.patch"
    done
    sed -i '' '/swlauncher/d' "$ROOT/scripts/build-mac-gdi.sh" "$ROOT/scripts/build-button-capture.sh"
    rm "$ROOT/.swlauncher-fixes-9" "$ROOT"/scripts/patches/swlauncher-*.patch
    for place in "$WINE_APP/Contents/Resources/wine/lib/wine/x86_64-windows" "$WINEPREFIX/drive_c/windows/system32/wbem"; do
        mv "$place/wbemprox.dll.stock" "$place/wbemprox.dll"
    done
    for place in "$WINE_APP/Contents/Resources/wine/lib/wine/x86_64-windows" "$WINEPREFIX/drive_c/windows/system32"; do
        for name in netprofm kernel32 kernelbase glu32; do mv "$place/$name.dll.stock" "$place/$name.dll"; done
        rm "$place/swlflush.dll" "$place/swlnurbs.dll"
    done
    "$ROOT/scripts/build-mac-gdi.sh"
    "$ROOT/scripts/build-button-capture.sh"
fi
if wants scroll; then try 'without the fix'; (( net > 0 )) || fail 'the fix is not what makes the difference'; fi
if wants open; then open_file 'without the fix' 'error=1'; fi
if wants network; then network 'without the fix'; (( empty > 0 )) || fail 'the test no longer sees the endless loop'; fi
if wants windows; then windows 'without the fix'; slow_walk=$walk slow_lookup=$lookup slow_message=$message; fi

# Without the fix it may or may not get stuck here, so only look which function it used.
if wants freeze; then freeze 'without the fix' '(|threads=* swlflush=0)'; fi

if wants focus; then focus 'without the fix' 'hidden=0 edit=0 shown=0 closed=0'; fi
if wants relations; then relations 'without the fix' 'ok=1 relation=0 plain=1 push=1 elsewhere=0'; fi
if wants nurbs; then nurbs 'without the fix'; [[ "$drawn" != *PASSED* ]] || fail 'the test no longer sees the missing NURBS functions'; fi

started=$SECONDS
SWL_MIN_FREE=1 /bin/bash "$here/install.sh" update
print "the update took $(( SECONDS - started )) seconds"
with_fixes 'updated'
if wants windows; then
    # Usually about twice as quick; busy runners vary.
    (( walk * 3 < slow_walk * 2 )) || fail 'walking through the windows is not quicker'
    (( message < slow_message )) || fail 'messages with hooks are not quicker'
    (( lookup * 2 < slow_lookup )) || fail 'asking for the network is not quicker'
fi
SWL_MIN_FREE=1 /bin/bash "$here/install.sh" update | tee "$work/again" | grep 'up to date'
cat "$work/again"
version="$(sed -n 's/^VERSION=//p' "$here/install.sh")"
grep -qE "^Fixes for Wine +$version +$version$" "$work/again" || fail 'the versions are not listed'

# Force Quit, with the real Wine and a launcher that hangs.
app="$HOME/Applications/SolidWorks.app"
mkdir -p "$app/Contents/MacOS"
print '#!/bin/bash\ntrap "" TERM\nwhile true; do sleep 1; done' > "$app/Contents/MacOS/launch"; chmod +x "$app/Contents/MacOS/launch"
"$app/Contents/MacOS/launch" &
wine ping -n 600 127.0.0.1 > /dev/null 2>&1 &
sleep 15
ps -axo comm= | grep -q 'SolidWorksWine/.*/wineserver$' || fail 'Wine did not start for the force quit test'
/bin/bash "$here/install.sh" force-quit | tee "$work/quit"
grep -q '^SOLIDWORKS is closed (' "$work/quit" || fail 'force quit did not say that it worked'
if ps -axo args= | grep -E 'SolidWorks[.]app/Contents/MacOS/launch|SolidWorksWine/.*/wineserver$|[P]ING'; then fail 'force quit left something behind'; fi
rm -r "$app"
wine cmd /c 'echo starts again' 2> /dev/null | grep 'starts again' || fail 'Wine does not start after a force quit'
wineserver -k || true; wineserver -w
print 'all passed'
