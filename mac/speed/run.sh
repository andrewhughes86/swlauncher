#!/bin/zsh
# Measures SOLIDWORKS on this Mac. It opens SOLIDWORKS, does a fixed set of work in new files of its own,
# quits SOLIDWORKS and shows the times. Then it sends them to a secret page (gist) of your own GitHub account
# if "gh" is signed in here; otherwise it copies them and opens the page to paste them into.
#   zsh run.sh             everything
#   zsh run.sh --look      only look at where the time goes, about 3 minutes
#   zsh run.sh --start     only look at how SOLIDWORKS starts, about 2 minutes
#   zsh run.sh --keep      do not send, only show and save
set -eu
SOURCE="${SWL_SPEED_SOURCE:-https://raw.githubusercontent.com/andrewhughes86/swlauncher/main/mac/speed}"
stop() { print -u2 "\nStopped: $*"; exit 1; }
[[ "$(uname -s)" == Darwin ]] || stop 'this script is for macOS.'
kit="$HOME/SolidWorksMakerMac" app="$HOME/Applications/SolidWorks.app"
[[ -d "$app" && -f "$kit/scripts/env.sh" ]] || stop 'SOLIDWORKS is not installed here by swlauncher.'
if ps -axo args= | grep -i 'sldworks[.]exe' > /dev/null; then
  stop 'SOLIDWORKS is open. Save your work and quit it, wait half a minute, then run this again.'
fi
keep=0 look=0 start=0
for option in "$@"; do
  case "$option" in
    --keep) keep=1 ;;
    --look) look=1 ;;
    --start) start=1 ;;
    *) stop "unknown option $option" ;;
  esac
done
# Look for gh before env.sh changes the PATH.
gh=''
for candidate in "$(command -v gh || true)" /opt/homebrew/bin/gh /usr/local/bin/gh "$HOME/.local/bin/gh"; do
  if [[ -z "$gh" && -x "$candidate" ]] && "$candidate" auth status > /dev/null 2>&1; then gh="$candidate"; fi
done
if (( start )); then
  print 'This opens SOLIDWORKS, records what it waits for, and quits it. It takes about 2 minutes.'
  print 'Sign in if SOLIDWORKS asks for it; otherwise leave the mouse and keyboard alone.'
else cat <<'TEXT'
This measures SOLIDWORKS. It takes 3 to 6 minutes and works on its own:
  - it opens SOLIDWORKS, builds a test part and an assembly, turns them, saves, reopens, and quits SOLIDWORKS
  - sign in if SOLIDWORKS asks for it; after that, leave the mouse and keyboard alone
  - close other programs first and plug the Mac in
SOLIDWORKS must not be open on another computer with the same account.
TEXT
fi
if (( keep )); then print 'The results stay on this Mac.'
elif [[ -n "$gh" ]]; then print 'The results go to a secret page of your GitHub account. Only people with its address can see it.'
else print 'At the end the results are copied and a GitHub page opens. That page is PUBLIC; nothing is posted until you do it.'; fi
if [[ "${SWL_YES:-0}" != 1 ]]; then
  print -n 'Press Return to start, or type n and Return to stop. '
  read -r reply < /dev/tty || exit 1
  [[ -z "$reply" ]] || exit 0
fi
here="${0:A:h}"
if [[ ! -f "$here/run.py" || ! -f "$here/Speed.cs" ]]; then
  here="$(mktemp -d /private/tmp/swl-speed.XXXXXX)"
  for file in run.py Speed.cs; do curl -fsSL "$SOURCE/$file" -o "$here/$file" || stop "could not download $file."; done
fi
"$kit/scripts/01-storage.sh" --existing > /dev/null || stop 'could not open the disk image with SOLIDWORKS.'
source "$kit/scripts/env.sh"
export SWL_SPEED_VOL="$VOL" SWL_SPEED_GH="$gh" SWL_SPEED_KEEP=$keep SWL_SPEED_LOOK=$look SWL_SPEED_START=$start SWL_SPEED_APP="$app" SWL_SPEED_KIT="$kit"
exec caffeinate -di python3 "$here/run.py" "$here/Speed.cs"
