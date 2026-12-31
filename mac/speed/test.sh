#!/bin/zsh
# Runs on a GitHub Mac: run.sh with a stand-in for SOLIDWORKS, Wine and gh.
set -eu
[[ "${GITHUB_ACTIONS:-}" == true ]] || { print 'This writes to the home folder. It is only for GitHub runners.'; exit 1; }
here="${0:A:h}"
fail() { print "FAIL: $*"; exit 1; }
work="$(mktemp -d /private/tmp/speed-test.XXXXXX)"
kit="$HOME/SolidWorksMakerMac" app="$HOME/Applications/SolidWorks.app"
[[ ! -e "$kit" && ! -e "$app" ]] || fail 'something is installed here'
mkdir -p "$kit/scripts" "$app/Contents/MacOS" "$work"/{bin,gh,vol/tools,prefix/drive_c}
print '#!/bin/zsh' > "$kit/scripts/01-storage.sh"; chmod +x "$kit/scripts/01-storage.sh"
print "export WINEPREFIX=$work/prefix VOL=$work/vol PATH=$work/bin:\$PATH" > "$kit/scripts/env.sh"
print 'export SW_TENANT=OI1000123456\nexport SW_MAC_FILE_PANEL=0' > "$kit/config.local.zsh"
print '"RetinaMode"="y"' > "$work/prefix/user.reg"
# A busy program that looks like SOLIDWORKS in the list of processes.
print '#include <time.h>\nint inner(int n){return n*3;}\nint main(){volatile int x=0;time_t t=time(0);while(time(0)-t<200)x=inner(x+1);}' > "$work/cad.c"
clang -O0 -o "$work/cad" "$work/cad.c"
cat > "$app/Contents/MacOS/SolidWorks" <<FAKE
#!/bin/bash
(exec -a 'C:\\Program Files\\SW\\sldworks.exe' "$work/cad") > /dev/null 2>&1 &
FAKE
chmod +x "$app/Contents/MacOS/SolidWorks"
/usr/libexec/PlistBuddy -c 'Add :CFBundleExecutable string SolidWorks' -c 'Add :CFBundleIdentifier string test.cad' -c 'Add :CFBundlePackageType string APPL' "$app/Contents/Info.plist" > /dev/null
cat > "$work/bin/wine" <<'FAKE'
#!/bin/bash
step() { echo "begin|$1|0"; sleep "$2"; echo "end|$1|0|$(($2 * 1000)).0|$3"; }
case "$1" in
    *SwReady.exe) echo StartupProcessCompleted=True ;;
    winepath) echo "$3" ;;
    *csc.exe) for a in "$@"; do case "$a" in /out:*) touch "${a#/out:}" ;; esac; done ;;
    *swl-speed-*.exe)
        echo "$2 ${3:-}" >> "${0%/bin/wine}/args"
        echo 'value|SOLIDWORKS|35.0.0'; echo 'module|200000000|10000000|sldworks.exe'; echo 'look|idle|  in 7 ntdll.dll+1'; echo 'begin|new part|0'; sleep 0.2; echo 'end|new part|0|200.0|'
        step 'turn the part, shaded' 4 'fps=10.0'; step 'profile turning' 9 ''
        echo "error|save the part|$HOME/x jane@example.com"
        step 'ask SOLIDWORKS to quit' 1 ''; pkill -f 'SW.sldworks[.]exe' ;;
    *) echo "unexpected: $*" >&2; exit 9 ;;
esac
FAKE
print '#!/bin/bash\n[ "$1" = auth ] && exit 0\nshift 4; mkdir -p "$SENT"; cp "$@" "$SENT/"; echo https://gist.github.com/x' > "$work/gh/gh"
chmod +x "$work/bin/wine" "$work/gh/gh"
export SWL_YES=1 SENT="$work/sent"

PATH="$work/gh:$PATH" zsh "$here/run.sh" | tee "$work/out"
grep -q 'Sent to https://gist' "$work/out" || fail 'not sent'
s="$SENT/summary.txt"
grep -q 'fps=10.0' "$s" || fail 'a step is missing'
grep -qE 'graphics [0-9N].*sldworks [0-9]+%' "$s" || fail 'the use of the processor is missing'
grep -qE 'quitting +[0-9.]+ s' "$s" || fail 'the time to quit is missing'
grep -qE '^[0-9]+ \[0.*;main \(cad\);inner' "$SENT/profile-turning.txt" || fail 'the profile does not show the busy function'
if grep -rnE "$HOME|jane|OI1000" "$SENT"; then fail 'something private is in the results'; fi
grep -qE 'profile turning +0: [0-9]+%' "$s" || fail 'the use of each thread is missing'
grep -q '^idle:   in 7 ntdll.dll+1' "$SENT/callers.txt" || fail 'the callers are missing'
if grep -q 'profiles only' "$s"; then fail 'the full test was not run'; fi
# The short run, the way a user starts it.
rm -r "$SENT"
SWL_SPEED_SOURCE="file://$here" PATH="$work/gh:$PATH" zsh -c 'curl -fsSL "$SWL_SPEED_SOURCE/look.sh" | zsh' | tee "$work/out"
grep -q 'profiles only' "$s" || fail 'the short run was not used'
grep -q 'C:.swl-speed-[0-9]* look' "$work/args" || fail 'the test program was not told'
# While SOLIDWORKS is open it must not start.
"$app/Contents/MacOS/SolidWorks"; sleep 1
if zsh "$here/run.sh" --keep > "$work/out" 2>&1; then fail 'it ran while SOLIDWORKS was open'; fi
grep -q 'SOLIDWORKS is open' "$work/out" || fail 'wrong reason'
pkill -f 'SW.sldworks[.]exe'
# The next test starts from an empty Mac.
rm -r "$kit" "$app" "$HOME/Library/Application Support/swlauncher-mac"
print 'All good'
