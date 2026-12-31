#!/bin/zsh
# For one Mac, not for everyone: builds the newest experiment into the installed SOLIDWORKS and measures it.
# It first saves every file it changes. To put them back:
#   zsh ~/Library/Application\ Support/swlauncher-mac/try/undo.sh
# Running this again first goes back to the released version, and so does a normal update.
set -eu
check_answers() ( # check_answers WORK KIT SOURCE, in a shell of its own because of env.sh
    work="$1" try_source="$3"
    source "$2/scripts/env.sh"
    compiler="$(sw_mingw_bin)/x86_64-w64-mingw32-clang"
    for name in hook window; do
        mkdir "$work/$name"
        curl -fsSL "$try_source/$name-test.c" -o "$work/$name.c"
        "$compiler" -O1 -o "$work/$name/sldworks.exe" "$work/$name.c" -lole32 -luser32
        wine "$work/$name/sldworks.exe" < /dev/null > "$work/$name.out" & app=$!
        for _ in {1..120}; do kill -0 $app 2> /dev/null || break; sleep 1; done
        kill $app 2> /dev/null || true
        print "${name}s: $(tr -d '\r' < "$work/$name.out")"
        grep -q ' wrong=0' "$work/$name.out" || failed=1
    done
    wineserver -k || true
    wineserver -w
    [[ -z "${failed:-}" ]]
)
measure() { # measure WORK SOURCE: what to look at in this experiment
    curl -fsSL "$2/speed/run.sh" -o "$1/run.sh" || { print -u2 'The speed test could not be downloaded.'; exit 1; }
    SWL_YES=1 SWL_SPEED_SOURCE="$2/speed" /bin/zsh "$1/run.sh" --start
}
main() {
    local source="${SWL_TRY_SOURCE:-https://raw.githubusercontent.com/andrewhughes86/swlauncher/quick-mac/mac}"
    local kit="$HOME/SolidWorksMakerMac" saved="$HOME/Library/Application Support/swlauncher-mac/try"
    local work wine_dir system src file version n=0
    stop() { print -u2 "\nStopped: $*"; exit 1; }
    [[ -f "$kit/.swlauncher" && -d "$HOME/Applications/SolidWorks.app" ]] || stop 'SOLIDWORKS is not installed here by swlauncher.'
    if ps -axo args= | grep -i 'sldworks[.]exe' > /dev/null; then stop 'SOLIDWORKS is open. Save your work and quit it, then paste the line again.'; fi
    while ps -axo comm= | grep -q 'SolidWorksWine/.*/wineserver$'; do
        (( n )) || print 'Waiting for SOLIDWORKS to finish closing.'
        (( ++n < 45 )) || stop 'SOLIDWORKS is still closing. Wait a minute, then paste the line again.'
        sleep 2
    done
    work="$(mktemp -d /private/tmp/swl-try.XXXXXX)"
    curl -fsSL "$source/install.sh" -o "$work/install.sh" || stop 'the download failed.'
    version="$(shasum -a 256 "$work/install.sh" | cut -c 1-16)"
    # The second experiment was built before this script wrote the version down.
    if [[ -f "$kit/.swlauncher-fixes-try" && -d "$saved" && ! -f "$saved/built" ]] &&
        grep -q swlauncher_hook_changes "$kit/scripts/patches/swlauncher-windows.patch"; then
        print bfc58e917ad7f2ea > "$saved/built"
    fi
    if [[ -f "$saved/undo.sh" && -f "$kit/.swlauncher-fixes-try" && "$(cat "$saved/built" 2> /dev/null)" == "$version" ]]; then
        print 'The newest experiment is already built in.'
        measure "$work" "$source"
        return
    fi
    if [[ -f "$saved/undo.sh" ]]; then /bin/zsh "$saved/undo.sh" < /dev/null || stop 'could not go back to the released version first.'; fi
    "$kit/scripts/01-storage.sh" --existing < /dev/null > /dev/null || stop 'could not open the disk image with SOLIDWORKS.'
    wine_dir="$(source "$kit/scripts/env.sh" && print -r -- "$WINE_APP/Contents/Resources/wine/lib/wine")"
    system="$(source "$kit/scripts/env.sh" && print -r -- "$WINEPREFIX/drive_c/windows/system32")"
    src="$(source "$kit/scripts/env.sh" && print -r -- "$SW_BUILD_DIR/src-wine-$WINE_VERSION")"

    # Every file that the experiment changes or adds, as "saved copy, its place".
    rm -rf "$saved.new"; mkdir -p "$saved.new"
    for file in "$wine_dir"/x86_64-unix/{win32u,winemac,opengl32}.so(N) \
        "$wine_dir"/x86_64-windows/{wbemprox,netprofm,comdlg32,gdi32,opengl32}.dll(N) \
        "$system"/{netprofm,comdlg32,gdi32,opengl32}.dll(N) "$system/wbem/wbemprox.dll"(N) \
        "$src"/dlls/win32u/*.[ch](N) "$src/dlls/netprofm/list.c"(N) "$src/dlls/wbemprox/builtin.c"(N) \
        "$src/dlls/comdlg32/itemdlg.c"(N) "$src"/dlls/winemac.drv/*.[chm](N) \
        "$kit/scripts/build-mac-gdi.sh" "$kit/scripts/swlauncher-network.sh"(N) "$kit"/.swlauncher-fixes-*(N); do
        n=$(( n + 1 ))
        cp "$file" "$saved.new/$n" || stop 'could not save the installed files.'
        print -r -- "$n $file" >> "$saved.new/list"
    done
    cat > "$saved.new/undo.sh" <<'UNDO'
#!/bin/zsh
# Written by try.sh: puts the released version of the fixes back.
set -eu
here="${0:A:h}" kit="$HOME/SolidWorksMakerMac"
if ps -axo comm= | grep -q 'SolidWorksWine/.*/wineserver$'; then
    print -u2 'SOLIDWORKS is still running. Quit it, wait half a minute, then run this again.'; exit 1
fi
"$kit/scripts/01-storage.sh" --existing < /dev/null > /dev/null
rm -f "$kit"/.swlauncher-fixes-*(N)
while read -r number place; do
    cmp -s "$here/$number" "$place" && continue
    cp "$here/$number" "$place.swl-undo"
    [[ ! -x "$place" ]] || chmod +x "$place.swl-undo"
    mv -f "$place.swl-undo" "$place"
done < "$here/list"
mv "$here" "$here.done.$$" && rm -rf "$here.done.$$"
print 'The released version is back.'
UNDO
    mv "$saved.new" "$saved"

    print 'Building the experiment into Wine. This takes about a minute.'
    rm -f "$kit"/.swlauncher-fixes-5
    if ! SWL_TRY=1 /bin/bash "$work/install.sh" update < /dev/null > "$work/log" 2>&1; then
        tail -n 40 "$work/log"
        /bin/zsh "$saved/undo.sh" < /dev/null
        stop 'the experiment could not be built. SOLIDWORKS is as it was before. Please copy the text above to me.'
    fi
    print 'Checking the answers of the new Wine. This takes about a minute.'
    if ! check_answers "$work" "$kit" "$source" > "$work/check" 2>&1; then
        grep -v ':fixme:' "$work/check" | tail -n 30
        /bin/zsh "$saved/undo.sh" < /dev/null
        stop 'the check found a mistake in the experiment. SOLIDWORKS is as it was before. Please copy the text above to me.'
    fi
    grep -E '^(hooks|windows): ' "$work/check"
    # The name of a release would hide the Update button of the next release.
    print "try $(cat "$kit/.swlauncher-fixes-5") $(date '+%m-%d %H:%M')" > "$kit/.swlauncher-fixes-try"
    rm "$kit/.swlauncher-fixes-5"
    print "$version" > "$saved/built"
    print 'Built. If SOLIDWORKS misbehaves, quit it and paste this line to go back:'
    print '  zsh ~/Library/Application\\ Support/swlauncher-mac/try/undo.sh'
    print ''
    measure "$work" "$source"
}
main
