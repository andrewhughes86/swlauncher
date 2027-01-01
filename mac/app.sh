#!/bin/zsh
# Builds the newest "SOLIDWORKS Setup" of this branch on this Mac and puts it in place of the installed one:
#   curl -fsSL https://raw.githubusercontent.com/andrewhughes86/swlauncher/app-look/mac/app.sh | zsh
# Only that app changes; SOLIDWORKS can stay open. To go back to the released app:
#   curl -fsSL https://raw.githubusercontent.com/andrewhughes86/swlauncher/main/mac/install.sh | bash
main() {
    set -eu
    local source="${SWL_APP_SOURCE:-https://raw.githubusercontent.com/andrewhughes86/swlauncher/app-look}"
    local app="$HOME/Applications/SOLIDWORKS Setup.app" work file n=0
    stop() { print -u2 "\nStopped: $*"; exit 1; }
    xcrun --find swiftc > /dev/null 2>&1 || stop "Apple's Command Line Tools are missing. Run  xcode-select --install  first."
    work="$(mktemp -d /private/tmp/swl-app.XXXXXX)"
    mkdir "$work/mac"
    print 'Downloading'
    for file in Cargo.toml LICENSE mac/Setup.swift mac/install.sh mac/build.sh mac/icon.png; do
        curl -fsSL "$source/$file" -o "$work/$file" || stop "could not download $file."
    done
    print 'Building SOLIDWORKS Setup (about a minute)'
    bash "$work/mac/build.sh" > "$work/build.log" 2>&1 || {
        grep -A3 'error' "$work/build.log" | head -n 40 || true
        tail -n 5 "$work/build.log"
        stop 'it could not be built, so nothing was changed. Please send the lines above.'
    }
    if pgrep -f "$app/Contents/MacOS/" > /dev/null; then
        print 'Closing the open SOLIDWORKS Setup'
        osascript -e 'tell application id "io.github.swlauncher.Setup" to quit' > /dev/null 2>&1 || true
        while pgrep -f "$app/Contents/MacOS/" > /dev/null; do
            (( ++n < 20 )) || stop 'SOLIDWORKS Setup is still open. Quit it, then paste the line again.'
            sleep 0.5
        done
    fi
    mkdir -p "$HOME/Applications"
    [[ ! -e "$app" ]] || mv "$app" "$work/previous.app"
    if ! ditto "$work/dist-mac/SOLIDWORKS Setup.app" "$app"; then
        [[ ! -e "$work/previous.app" ]] || { rm -rf "$app"; mv "$work/previous.app" "$app"; }
        stop 'the new app could not be put in place. The old one is still there.'
    fi
    # Finder and the Dock remember icons; this makes them look again.
    touch "$app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app" 2> /dev/null || true
    [[ "${SWL_NO_OPEN:-0}" == 1 ]] || open "$app"
    print 'Done. SOLIDWORKS Setup is open, with the new buttons and icon.'
}
main
