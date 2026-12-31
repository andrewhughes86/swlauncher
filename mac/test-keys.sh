#!/bin/zsh
# Runs on a GitHub Mac after the kit's setup.sh: presses the usual SOLIDWORKS shortcuts on a Mac
# keyboard and compares what a Windows program gets.
set -eu
[[ "${GITHUB_ACTIONS:-}" == true ]] || { print 'This presses keys. It is only for GitHub runners.'; exit 1; }
here="${0:A:h}"
source ~/SolidWorksMakerMac/scripts/env.sh
work="$(mktemp -d /private/tmp/keys.XXXXXX)"
mkdir -p ~/keys
exec > >(tee ~/keys/result.txt)
"$(sw_mingw_bin)/x86_64-w64-mingw32-clang" -O1 -Wall -o "$work/sldworks.exe" "$here/keys-test.c" -luser32
/usr/bin/clang -Wall -o "$work/press" "$here/press.c" -framework ApplicationServices
"$ROOT/scripts/06-settings.sh" > /dev/null 2>&1
wineserver -k || true; wineserver -w
grep -A12 'Wine..Mac Driver\]' "$WINEPREFIX/user.reg" || true

WINEDEBUG=+key wine "$work/sldworks.exe" 240 > "$work/out" 2> "$work/err" & app=$!
sleep 12
"$work/press" click; sleep 1
bad=0
try() { # try NAME MODIFIERS KEYCODE WANTED
    local before=$(wc -l < "$work/out") got
    "$work/press" $2 $3; sleep 0.35
    got="$(tail -n +$((before + 1)) "$work/out" | tr -d '\r' | paste -sd, -)"
    if [[ "$got" == "$4" ]]; then print "ok      $1"
    else print "BROKEN  $1: wanted $4, got ${got:-nothing}"; bad=$((bad + 1)); fi
    if [[ "$got" == *'focus lost'* || -z "$got" ]]; then
        screencapture -x "$work/${1//[^A-Za-z0-9]/_}.png" || true
        "$work/press" - 53; "$work/press" click; sleep 0.7
    fi
}
letters=(A 0 41 B 11 42 C 8 43 D 2 44 E 14 45 F 3 46 G 5 47 H 4 48 I 34 49 J 38 4A K 40 4B L 37 4C M 46 4D N 45 4E
         O 31 4F P 35 50 Q 12 51 R 15 52 S 1 53 T 17 54 U 32 55 V 9 56 W 13 57 X 7 58 Y 16 59 Z 6 5A)
for name code vk in $letters; do try "Command-$name" c $code "ctrl+$vk"; done
for name code vk in 1 18 31 2 19 32 3 20 33 4 21 34 5 23 35 6 22 36 7 26 37 8 28 38; do try "Command-$name" c $code "ctrl+$vk"; done
try 'right Command-O' C 31 ctrl+4F
try 'Control-O' t 31 ctrl+4F
try 'Control-S' t 1 ctrl+53
try 'Command-Shift-S' cs 1 ctrl+shift+53
try 'Command-Shift-Z' cs 6 ctrl+shift+5A
try 'Command-Shift-B' cs 11 ctrl+shift+42
try 'Command-Shift-Tab' cs 48 ctrl+shift+09
try 'Command-Tab' c 48 ctrl+09
try 'Control-Tab' t 48 ctrl+09
try 'Control-Shift-Tab' ts 48 ctrl+shift+09
try 'Command-Delete' c 51 ctrl+08
try 'Command-Return' c 36 ctrl+0D
try 'Command-Space' c 49 ctrl+20
try 'Command-F1' c 122 ctrl+70
try 'Command-F6' c 97 ctrl+75
for name code vk in F 3 46 E 14 45 V 9 56 Return 36 0D left 123 25 right 124 27; do try "Option-$name" o $code "alt+$vk"; done
for name code vk in left 123 25 right 124 27 down 125 28 up 126 26; do
    try "$name" - $code $vk; try "Shift-$name" s $code "shift+$vk"
    try "Command-$name" c $code "ctrl+$vk"; try "Control-$name" t $code "ctrl+$vk"
done
for name code vk in F1 122 70 F2 120 71 F3 99 72 F4 118 73 F5 96 74 F6 97 75 F7 98 76 F8 100 77 F9 101 78 F10 109 79 F11 103 7A F12 111 7B; do
    try $name - $code $vk
done
for name code vk in S 1 53 G 5 47 F 3 46 Z 6 5A Space 49 20 Return 36 0D Tab 48 09 Escape 53 1B Delete 51 08 'forward Delete' 117 2E; do
    try "$name" - $code $vk
done
try 'Shift-Z' s 6 shift+5A
try 'Command-O again' c 31 ctrl+4F
print "$bad broken"
kill $app 2>/dev/null || true
wineserver -k || true; wineserver -w
grep -m 12 'keycode 31' "$work/err" || true
cp "$work"/*.png "$work/out" "$work/err" ~/keys/ 2>/dev/null || true
