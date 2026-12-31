#!/bin/zsh
# The short run: where SOLIDWORKS spends its time. The same as "run.sh --look".
set -eu
SOURCE="${SWL_SPEED_SOURCE:-https://raw.githubusercontent.com/andrewhughes86/swlauncher/main/mac/speed}"
folder="$(mktemp -d /private/tmp/swl-look.XXXXXX)"
curl -fsSL "$SOURCE/run.sh" -o "$folder/run.sh"
exec zsh "$folder/run.sh" --look
