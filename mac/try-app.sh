#!/bin/zsh
# Switches this Mac to the test versions of SOLIDWORKS Setup on this branch, and installs the newest one.
# After this, "Check for updates" in the app gets the next ones. To go back to normal releases:
#   rm ~/Library/Application\ Support/swlauncher-mac/channel
main() {
    set -eu
    local app="$HOME/Applications/SOLIDWORKS Setup.app" mine="$HOME/Library/Application Support/swlauncher-mac" n=0
    local work="$(mktemp -d /private/tmp/swl-app.XXXXXX)"
    curl -fsSL https://raw.githubusercontent.com/andrewhughes86/swlauncher/custom-tab/mac/install.sh -o "$work/install.sh"
    osascript -e 'tell application id "io.github.swlauncher.Setup" to quit' > /dev/null 2>&1 || true
    while pgrep -f "$app/Contents/MacOS/" > /dev/null; do
        (( ++n < 20 )) || { print 'Quit SOLIDWORKS Setup, then paste the line again.'; exit 1; }
        sleep 0.5
    done
    mkdir -p "$mine"
    print custom-tab > "$mine/channel"
    bash "$work/install.sh"
}
main
