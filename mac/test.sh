#!/bin/bash
# Runs on a GitHub Mac: everything around the kit, with a stand-in for the kit's installer.
set -eu
[ "${GITHUB_ACTIONS:-}" = true ] || { echo 'This writes to the home folder. It is only for GitHub runners.'; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"
export SWL_YES=1 SWL_NO_OPEN=1 SWL_MIN_FREE=1 SWL_REPORTS=someone/private
mine="$HOME/Library/Application Support/swlauncher-mac"
fail() { echo "FAIL: $*"; exit 1; }

/bin/bash -n "$here/install.sh"
/bin/bash "$here/install.sh" check
/bin/bash "$here/install.sh" download
real="$HOME/SolidWorksMakerMac/scripts/install-guided.sh"
[ -f "$real" ] || fail 'kit not unpacked'
for f in "$HOME"/SolidWorksMakerMac/{setup.sh,scripts/*.sh}; do /bin/zsh -n "$f" || fail "$f"; done
cp "$real" "$HOME/real-installer"

cat > "$real" <<'FAKE'
print "mode $SW_INSTALLER_UI in $HOME, user $(id -un), host $(scutil --get LocalHostName)"
print 'https://oi1-x-space.3dexperience.3ds.com:443/enovia?ticket=ST-1-abc CASTGC=TGT-99-AbCdEf-cas'
print 'JSESSIONID=0123456789ABCDEF; mail jane@example.com -tenant=OI1000123456'
print 'x 9f8e7d6c5b4a39281706f5e4d3c2b1a09f8e7d6c5b4a3928'
print -u2 'the SOLIDWORKS MSI failed with code 1603'
printf '10%%\r50%%\r100%%\n'
repeat 9000 print 'filler line to make this long'
print -u2 'last words'
exit 7
FAKE
mkdir -p "$HOME/SolidWorksMakerMac/logs"
for i in $(seq 1 15); do yes "log $i" | head -n 3000 > "$HOME/SolidWorksMakerMac/logs/part$i.log"; done
if /bin/bash "$here/install.sh" terminal > "$HOME/out.txt" 2>&1; then fail 'a failed install reported success'; fi
grep -q 'code 7' "$HOME/out.txt" || { tail -5 "$HOME/out.txt"; fail 'exit code lost'; }
grep -q 'last words' "$mine/report.txt" || fail 'the last lines are missing'
size=$(wc -c < "$mine/report.txt"); [ "$size" -lt 65000 ] || fail "report is $size bytes"
[ "$(cat "$mine/reports")" = someone/private ] || fail 'report address not kept'
[ -x "$HOME/Desktop/Send SOLIDWORKS Report.command" ] || fail 'no report button'

# The same secrets near the end, where they are not cut away.
sed -i '' '/^repeat/d' "$real"; rm "$mine/install.log"
if /bin/bash "$here/install.sh" terminal > /dev/null 2>&1; then fail 'a failed install reported success'; fi
for bad in ST-1 TGT-99 AbCdEf 'enovia?' 0123456789 jane 9f8e OI1000 "$HOME" "$(scutil --get LocalHostName)"; do
    if grep -qF -- "$bad" "$mine/report.txt"; then fail "$bad is in the report"; fi
done
grep -q 'mode dialogs' "$mine/report.txt" || fail 'wrong installer mode'
grep -q '1603' "$mine/report.txt" || fail 'useful text was removed'
grep -q '^100%' "$mine/report.txt" || fail 'progress lines not reduced'
/bin/bash "$HOME/Desktop/Send SOLIDWORKS Report.command" > /dev/null || fail 'the button does not work'

# Firefox: the switch, applied to the real files, and what a website then sees.
kit="$HOME/SolidWorksMakerMac/scripts"
cp "$HOME/real-installer" "$real"
eval "$(sed -n '/^use_firefox() {/,/^}/p' "$here/install.sh")"
stop() { fail "$*"; }
ROOT="$HOME/SolidWorksMakerMac"; use_firefox; use_firefox
if grep -n Chrome "$real" "$kit/tools/installer-ui.zsh"; then fail 'Chrome is still mentioned'; fi
/bin/zsh -n "$real"; /bin/zsh -n "$kit/tools/installer-ui.zsh"; /bin/bash -n "$kit/open-dashboard.sh"
grep -q 'zsh "$ROOT/install.sh" --update' "$real" && fail 'the kit can still update itself'
[ "$(grep -c 'configure-shortcut.py' "$real")" = 2 ] || fail 'the finish step was not changed'
cat > "$HOME/site.py" <<'PY'
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.send_header('Content-Type', 'text/html'); self.end_headers()
        self.wfile.write(b"<script>fetch('/seen',{method:'POST',body:[navigator.userAgent,navigator.platform,navigator.oscpu].join('|')})</script>")
    def do_POST(self):
        body = self.rfile.read(int(self.headers['Content-Length'])).decode()
        open(sys.argv[1], 'w').write(self.headers['User-Agent'] + '|' + body)
        self.send_response(204); self.end_headers()
    def log_message(self, *a): pass
http.server.HTTPServer(('127.0.0.1', 8765), H).serve_forever()
PY
python3 "$HOME/site.py" "$HOME/seen" & site=$!
export SW_DASHBOARD_PROFILE="$HOME/profile"
# Twice with one profile, because the installer closes the browser and opens it again.
for round in 1 2; do
    rm -f "$HOME/seen"
    MOZ_HEADLESS=1 "$kit/open-dashboard.sh" http://127.0.0.1:8765/ > "$HOME/firefox.log" 2>&1 & page=$!
    for i in $(seq 1 40); do [ -s "$HOME/seen" ] && break; sleep 1; done
    [ -s "$HOME/seen" ] || { tail "$HOME/firefox.log"; fail "Firefox did not open the page (round $round)"; }
    echo "seen: $(cat "$HOME/seen")"
    grep -qE '^Mozilla/5.0 \(Windows NT 10.0.*\|Mozilla/5.0 \(Windows NT 10.0.*\|Win32\|Windows NT 10.0' "$HOME/seen" || fail 'not seen as Windows'
    kill "$page"; wait "$page" || true
    for i in $(seq 0 20); do
        left="$(ps -axo pid=,ppid=,stat=,command= | grep -F "$SW_DASHBOARD_PROFILE" | grep -v grep | cut -c1-260)" || true
        [ -n "$left" ] || break
        [ "$i" != 0 ] || echo "still there at first: $left"
        sleep 0.5
    done
    [ -z "$left" ] || { echo "$left"; fail 'Firefox was left running'; }
    echo "round $round: closed after $i half seconds"
done
kill "$site"

head -n 30 "$mine/report.txt"
if grep -q "Broken pipe" "$HOME/out.txt"; then fail "noise on screen"; fi
echo "report $size bytes; all passed"
