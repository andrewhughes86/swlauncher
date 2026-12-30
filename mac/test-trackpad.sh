#!/bin/zsh
# Runs on a GitHub Mac after the kit's setup.sh: swipes, as SOLIDWORKS gets them at each speed.
set -eu
[[ "${GITHUB_ACTIONS:-}" == true ]] || { print 'This moves the pointer. It is only for GitHub runners.'; exit 1; }
here="${0:A:h}"
fail() { print "FAIL: $*"; exit 1; }
source ~/SolidWorksMakerMac/scripts/env.sh
work="$(mktemp -d /private/tmp/swipe.XXXXXX)"
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -Wall -o "$work/sldworks.exe" "$here/wheel-test.c" -luser32
cp "$work/sldworks.exe" "$work/other.exe"
/usr/bin/clang -Wall -o "$work/swipe" "$here/swipe.c" -framework ApplicationServices
setting="$HOME/Library/Application Support/swlauncher-mac/trackpad"
mkdir -p "${setting:h}"; rm -f "$setting"

run() { # run PROGRAM SPEED...: one swipe for each speed, without starting the program again
    local program=$1 speed app; shift
    wine "$work/$program.exe" $# > "$work/$program.out" 2>/dev/null & app=$!
    sleep 12
    for speed in "$@"; do
        [[ $speed == default ]] || print $speed > "$setting"
        "$work/swipe"; sleep 2.5
    done
    for _ in {1..15}; do kill -0 $app 2>/dev/null || break; sleep 1; done
    screencapture -x "$work/$program.png" || true
    kill $app 2>/dev/null || true
    wineserver -k || true; wineserver -w
    tr -d '\r' < "$work/$program.out" | sed "s/^/$program: /"
}
run sldworks default 0 50 6
run other 25
lines=("${(@f)$(tr -d '\r' < "$work/sldworks.out")}")
# 600 pixels are 3600 of Wine's units, and a wheel click is 120. The other 800 pixels are glide.
[[ "$lines[1]" == 'messages=7 sum=840 odd=0' ]] || fail 'the normal speed is not 7 clicks'
[[ "$lines[2]" == *'sum=8400 '* ]] || fail 'speed 0 changes the scrolling'
[[ "$lines[3]" == *'sum=1800 odd=0' ]] || fail 'the fast speed is not 15 clicks'
[[ "$lines[4]" == 'messages=1 sum=120 odd=0' ]] || fail 'the slowest speed is not 1 click'
grep -q 'sum=8400 ' "$work/other.out" || fail 'other programs are changed too'
