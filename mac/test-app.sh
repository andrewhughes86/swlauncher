#!/bin/bash
# Runs on a GitHub Mac after build.sh: the real app clicks through every page, with stand-ins for the
# kit's installer. Pictures of the pages go to dist-mac/pages-*.
set -eu
[ "${GITHUB_ACTIONS:-}" = true ] || { echo 'This writes to the home folder. It is only for GitHub runners.'; exit 1; }
cd "$(dirname "$0")/../dist-mac"
fail() { echo "FAIL: $*"; exit 1; }
export SWL_MIN_FREE=1
kit="$HOME/SolidWorksMakerMac"
mine="$HOME/Library/Application Support/swlauncher-mac"
bash ../mac/install.sh download
real="$kit/scripts/install-guided.sh"
cp "$real" "$HOME/real-installer"

run() { # run NAME: the app from start to report, at most 90 seconds
    mkdir -p "pages-$1"
    SWL_SNAPSHOTS="$PWD/pages-$1" "SOLIDWORKS Setup.app/Contents/MacOS/setup" > "pages-$1/out.txt" 2>&1 & local app=$!
    for _ in $(seq 1 90); do kill -0 "$app" 2>/dev/null || break; sleep 1; done
    kill "$app" 2>/dev/null || true
    cat "pages-$1/out.txt"
    grep -q 'SNAPSHOTS DONE' "pages-$1/out.txt" || { tail -20 "$mine/install.log"; fail "$1 did not reach the end"; }
}

# Every message the kit can send, through its own functions.
cat > "$real" <<'FAKE'
set -eu
source "${0:A:h}/env.sh"
source "${0:A:h}/tools/installer-ui.zsh"
[[ "$installer_ui" == app ]] || exit 9
installer_message $'Welcome\nSecond line, with a back\\slash' 'Install'
installer_stage launcher 'opening Firefox'
print "address: $(installer_ask_dashboard)"
mkdir -p ~/Downloads; print x > ~/Downloads/3DEXPERIENCELauncher.msi
print "file: $(installer_choose_msi)"
installer_stage wine 'preparing Wine'; installer_notify 'You can leave this running.'; repeat 60 print 'compiling'; print 'newest line'; sleep 4
installer_stage components 'installing the 3DEXPERIENCE Launcher'; sleep 2
installer_stage start 'waiting for you in Firefox'
installer_emit wait 'Install SolidWorks from Firefox' 'Click Install next to SOLIDWORKS Design.' 'Waiting for you to click Install.' browser; sleep 4
installer_stage solidworks 'installing SolidWorks'
installer_emit wait 'Installing SolidWorks' 'Click Next on each page.' 'Running setup.exe'
repeat 5 { installer_notify 'SolidWorks is installed. Close the installer window to continue.'; sleep 1 }
installer_stage finish 'creating the Mac app'; sleep 2
[[ -z "${FAKE_FAIL:-}" ]] || { print 'License error 20'; installer_failed "$stage"; exit 5; }
installer_emit finished 'SolidWorks is opening.'
FAKE
run good
grep -q '^page finished-9' pages-good/out.txt || fail 'a good install did not end as finished'
grep -q '^address: https://' "$mine/install.log" || fail 'the address did not arrive'
grep -q '^file: .*/Downloads/3DEXPERIENCELauncher.msi' "$mine/install.log" || fail 'the file did not arrive'
for page in overview message url msi working waiting report; do grep -q "^page $page" pages-good/out.txt || fail "no $page page"; done
grep -q 'SolidWorks is installed. Close' "$mine/install.log" && fail 'still tells people to close the installer early'
[ "$(grep -c 'Leave the installer window open' "$mine/install.log")" = 1 ] || fail 'the advice is missing or repeated'
FAKE_FAIL=1 run failed
grep -q '^page failed-8' pages-failed/out.txt || fail 'a failed install did not show as failed'
grep -q 'License error 20' "$mine/report.txt" || fail 'the reason is not in the report'

# An installed SOLIDWORKS without the newest fix: the app offers the update.
cp -R "$kit/scripts" "$HOME/real-scripts"
for part in 01-storage build-shell32; do printf 'print "%s"\n' "$part" > "$kit/scripts/$part.sh"; done
cat > "$kit/scripts/build-mac-gdi.sh" <<FAKE
ROOT="$kit"; SRC=/nowhere
grep() { true }
print building; sleep 4
mingw_bin=
FAKE
printf 'ROOT="%s"; SRC=/nowhere\ngrep() { true }\nmingw_bin=\n' "$kit" > "$kit/scripts/build-button-capture.sh"
mkdir -p "$HOME/Applications/SolidWorks.app"
sed -i '' '1i\
#!/bin/zsh
' "$kit"/scripts/{01-storage,build-shell32,build-mac-gdi,build-button-capture}.sh
run update
grep -q '^page finished-9' pages-update/out.txt || fail 'the update did not end as finished'
[ -f "$kit/.swlauncher-fixes-9" ] || fail 'the update did not run'
version="$(sed -n 's/^VERSION=//p' ../mac/install.sh)"
[ "$(cat "$kit/.swlauncher-fixes-9")" = "$version" ] || fail 'the update did not write down its version'
grep -qE "^Fixes for Wine +none +$version\$" "$mine/install.log" || fail 'the versions are not listed'
grep -q 'SOLIDWORKS is already installed' "$mine/install.log" && fail 'the app refused to update'
# Force Quit: a launcher that hangs, then nothing at all.
mkdir -p "$HOME/Applications/SolidWorks.app/Contents/MacOS"
printf '#!/bin/bash\ntrap "" TERM\nwhile true; do sleep 1; done\n' > "$HOME/Applications/SolidWorks.app/Contents/MacOS/launch"
/bin/bash "$HOME/Applications/SolidWorks.app/Contents/MacOS/launch" & hanging=$!
sleep 1
bash ../mac/install.sh force-quit | tee "$HOME/quit.txt"
grep -q '^SOLIDWORKS is closed (1 ' "$HOME/quit.txt" || fail 'force quit did not say that it worked'
if kill -0 "$hanging" 2>/dev/null; then fail 'force quit left the launcher running'; fi
bash ../mac/install.sh force-quit | grep 'Nothing of SOLIDWORKS was running' || fail 'force quit found something that is not there'
rm -r "$HOME/Applications/SolidWorks.app" "$kit/scripts" "$kit/.swlauncher-fixes-9"
mv "$HOME/real-scripts" "$kit/scripts"

# The kit's real installer, up to its first question.
cp "$HOME/real-installer" "$real"
rm "$HOME/Downloads/3DEXPERIENCELauncher.msi"
( printf 'ok\n'; sleep 25 ) | /bin/bash 'SOLIDWORKS Setup.app/Contents/Resources/install.sh' engine > "$HOME/engine.txt" 2>&1 || true
grep '^@@sw' "$HOME/engine.txt" | cut -c1-160
grep -q '^@@sw.message.Start' "$HOME/engine.txt" || { tail -20 "$HOME/engine.txt"; fail 'the real installer did not greet'; }
grep -q '^@@sw.url.https://' "$HOME/engine.txt" || { tail -20 "$HOME/engine.txt"; fail 'the real installer did not reach the sign-in'; }
# "Check for updates": the app replaces itself with the newest release and opens that.
newest="$(bash ../mac/install.sh latest)"
echo "newest release: $newest"
echo "$newest" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' || fail 'the newest version was not found'
old_setup="$HOME/Applications/SOLIDWORKS Setup.app" setup="$HOME/Applications/SWLauncher.app"
# An update by version 0.6.2 or older puts the app in place under its old name: it takes the new one by itself.
rm -rf "$setup" "$old_setup"; cp -R 'SOLIDWORKS Setup.app' "$old_setup"
open "$old_setup" --args --updated
for _ in $(seq 1 30); do if pgrep -f "$setup/Contents/MacOS/setup" > /dev/null; then break; fi; sleep 1; done
pgrep -fl "$setup/Contents/MacOS/setup.*--updated" || fail 'the app did not open again under its new name'
[ ! -e "$old_setup" ] || fail 'the old name is still there'
pkill -f "$setup/Contents/MacOS/setup"; sleep 2
cp -R 'SOLIDWORKS Setup.app' "$old_setup"
rm -rf "$setup"; cp -R 'SOLIDWORKS Setup.app' "$setup"; touch "$setup/old"
SWL_REPLACE=1 "$setup/Contents/MacOS/setup" > /dev/null 2>&1 & old=$!
for _ in $(seq 1 60); do
    if ! kill -0 "$old" 2>/dev/null && pgrep -f "$setup/Contents/MacOS/setup" > /dev/null; then break; fi
    sleep 1
done
tail -n 3 "$mine/install.log"
if kill -0 "$old" 2>/dev/null; then fail 'the old app did not quit'; fi
pgrep -fl "$setup/Contents/MacOS/setup" || fail 'the new app did not open'
[ ! -e "$setup/old" ] || fail 'the app was not replaced'
[ ! -e "$old_setup" ] || fail 'the app is still there under its old name'
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$setup/Contents/Info.plist")" = "$newest" ] || fail 'not the newest version'
[ -z "$(ls -d "$HOME"/Applications/.swlauncher.* 2>/dev/null)" ] || fail 'a temporary folder was left behind'
pkill -f "$setup/Contents/MacOS/setup"
echo 'app: all passed'
