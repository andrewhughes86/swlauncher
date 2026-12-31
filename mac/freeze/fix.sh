#!/bin/zsh
# An experiment against SOLIDWORKS freezing on this Mac (see swlflush.c), then a recording in case it still does:
#   curl -fsSL https://raw.githubusercontent.com/andrewhughes86/swlauncher/crash/mac/freeze/fix.sh | zsh
# Changes kernel32.dll and kernelbase.dll of the Wine that runs SOLIDWORKS, after keeping copies. To go back:
#   zsh ~/Library/Application\ Support/swlauncher-mac/freeze/undo.sh
main() {
    set -eu
    local source="${SWL_FREEZE_SOURCE:-https://raw.githubusercontent.com/andrewhughes86/swlauncher/crash/mac}"
    local kit="$HOME/SolidWorksMakerMac" saved="$HOME/Library/Application Support/swlauncher-mac/freeze" work file name compiler i n=0
    stop() { print -u2 "\nStopped: $*"; exit 1; }
    [[ -d "$HOME/Applications/SolidWorks.app" && -f "$kit/scripts/env.sh" ]] || stop 'SOLIDWORKS is not installed here by swlauncher.'
    if ps -axo args= | grep -i 'sldworks[.]exe' > /dev/null; then
        stop 'SOLIDWORKS is still running. Quit it (Command-Option-Escape if it is frozen), wait half a minute, then paste the line again.'
    fi
    while ps -axo comm= | grep -q 'SolidWorksWine/.*/wineserver$'; do
        (( n )) || print 'Waiting for SOLIDWORKS to finish closing.'
        (( ++n < 30 )) || stop 'parts of SOLIDWORKS are still running. Restart the Mac, then paste the line again.'
        sleep 2
    done
    work="$(mktemp -d /private/tmp/swl-freeze.XXXXXX)"
    for file in freeze/swlflush.c freeze/flush-test.c freeze/flush.py crash.sh; do
        curl -fsSL "$source/$file" -o "$work/${file:t}" || stop "could not download $file."
    done
    "$kit/scripts/01-storage.sh" --existing > /dev/null || stop 'could not open the disk image with SOLIDWORKS.'
    (
        source "$kit/scripts/env.sh"
        compiler="$(sw_mingw_bin)/x86_64-w64-mingw32-clang"
        lib="$WINE_APP/Contents/Resources/wine/lib/wine/x86_64-windows" system="$WINEPREFIX/drive_c/windows/system32"
        "$compiler" -O1 -o "$work/flush-test.exe" "$work/flush-test.c"
        flush_test() { # flush_test NAME: sets answer
            wine "$work/flush-test.exe" < /dev/null > "$work/out" 2> /dev/null & local app=$!
            for i in {1..40}; do kill -0 $app 2> /dev/null || break; sleep 1; done
            kill -9 $app 2> /dev/null || true
            pkill -9 -f 'flush-test[.]exe' || true
            answer="$(tr -d '\r' < "$work/out")"
            print "$1: ${answer:-no answer}"
        }
        stop_wine() { wineserver -k || true; wineserver -w; }
        if [[ -f "$saved/undo.sh" ]]; then
            print 'The fix is already in.'
        else
            flush_test 'without the fix'
            stop_wine
            "$compiler" -O2 -shared -nostdlib -Wl,-e,DllMainCRTStartup "$work/swlflush.c" -lntdll -o "$work/swlflush.dll"
            # Prepare everything before changing anything.
            n=0
            for file in "$lib"/{kernel32,kernelbase}.dll "$system"/{kernel32,kernelbase}.dll; do
                (( ++n ))
                python3 -I "$work/flush.py" "$file" "$work/$n.new"
            done
            mkdir -p "$saved"
            n=0
            {
                print '#!/bin/zsh\n# Puts back the files that fix.sh changed.\nset -eu'
                print "if ps -axo args= | grep -i 'sldworks[.]exe' > /dev/null; then print 'Quit SOLIDWORKS first.'; exit 1; fi"
                print -r -- "${(qq)kit}/scripts/01-storage.sh --existing > /dev/null"
                for file in "$lib"/{kernel32,kernelbase}.dll "$system"/{kernel32,kernelbase}.dll; do
                    (( ++n ))
                    cp "$file" "$saved/$n.dll"
                    print -r -- "cp ${(qq)saved}/$n.dll ${(qq)file}.new && mv ${(qq)file}.new ${(qq)file}"
                done
                print -r -- "rm -f ${(qq)lib}/swlflush.dll ${(qq)system}/swlflush.dll"
                print -r -- "rm -r ${(qq)saved}"
                print "print 'The freeze fix is out. SOLIDWORKS is as it was before.'"
            } > "$work/undo.sh"
            cp "$work/undo.sh" "$saved/undo.sh"
            cp "$work/swlflush.dll" "$lib/swlflush.dll"; cp "$work/swlflush.dll" "$system/swlflush.dll"
            n=0
            for file in "$lib"/{kernel32,kernelbase}.dll "$system"/{kernel32,kernelbase}.dll; do
                (( ++n ))
                cp "$work/$n.new" "$file.new"; mv "$file.new" "$file"
            done
        fi
        for name in 1 2; do
            flush_test "with the fix, $name"
            if [[ "$answer" != 'threads=8 of 8 calls='*' swlflush=1' ]]; then
                stop_wine
                /bin/zsh "$saved/undo.sh"
                print -u2 '\nThe test with the fix failed, so it was taken out again. Please copy the lines above to Claude.'
                exit 1
            fi
        done
        stop_wine
    ) # no "||" here: it would switch off "set -e" inside
    print '\nThe fix is in. To take it out, quit SOLIDWORKS and paste:'
    print '  zsh ~/Library/Application\\ Support/swlauncher-mac/freeze/undo.sh\n'
    [[ "${SWL_ONLY_FIX:-0}" == 1 ]] || /bin/zsh "$work/crash.sh"
}
main
