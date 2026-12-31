#!/bin/zsh
# Records a crash of SOLIDWORKS on this Mac:
#   curl -fsSL https://raw.githubusercontent.com/andrewhughes86/swlauncher/crash/mac/crash.sh | zsh
# It saves what the last session left behind, opens SOLIDWORKS with Wine's error log on, waits until SOLIDWORKS is gone
# (or until you press Return because it hangs) and sends the result to a secret gist of your own GitHub account.
# It changes nothing in SOLIDWORKS, Wine or your files.
main() {
    set -eu
    local kit="$HOME/SolidWorksMakerMac" app="$HOME/Applications/SolidWorks.app" gh='' candidate work
    stop() { print -u2 "\nStopped: $*"; exit 1; }
    [[ -d "$app" && -f "$kit/scripts/env.sh" ]] || stop 'SOLIDWORKS is not installed here by swlauncher.'
    if ps -axo args= | grep -i 'sldworks[.]exe' > /dev/null; then
        stop 'SOLIDWORKS is still running. Quit it (or Force Quit it if it hangs), wait half a minute, then paste the line again.'
    fi
    for candidate in "$(command -v gh || true)" /opt/homebrew/bin/gh /usr/local/bin/gh "$HOME/.local/bin/gh"; do
        if [[ -z "$gh" && -x "$candidate" ]] && "$candidate" auth status > /dev/null 2>&1; then gh="$candidate"; fi
    done
    "$kit/scripts/01-storage.sh" --existing > /dev/null || stop 'could not open the disk image with SOLIDWORKS.'
    source "$kit/scripts/env.sh"
    work="$(mktemp -d /private/tmp/swl-crash.XXXXXX)"
    cat > "$work/crash.py" <<'PYTHON'
import bisect, collections, glob, os, re, shutil, subprocess, sys, time

GH, KIT, APP = sys.argv[1:4]
HOME, PREFIX = os.path.expanduser("~"), os.environ["WINEPREFIX"]
LOG = os.path.join(HOME, "Library/Logs/SolidWorksWine/main-runtime/solidworks-run.log")
OUT = os.path.join(HOME, "Library/Application Support/swlauncher-mac/crash", time.strftime("%Y-%m-%d_%H.%M.%S"))
ROAMING = glob.glob(PREFIX + "/drive_c/users/*/AppData/Roaming/SolidWorks/SOLIDWORKS 20*")
os.makedirs(OUT)
began = time.time()


def output(*command, timeout=30):
    try:
        return subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=timeout).stdout.decode("utf-8", "replace")
    except (OSError, subprocess.TimeoutExpired):
        return ""


NAMES = [n.strip() for n in (output("id", "-un"), output("id", "-F"), output("scutil", "--get", "LocalHostName"), output("scutil", "--get", "ComputerName"))]


def hide(text):
    text = text.replace(HOME, "~")
    for name in NAMES:
        for n in {name, name[:15]}:
            if len(n) > 2:
                text = re.sub(r"(?<![A-Za-z0-9])" + re.escape(n) + r"(?![A-Za-z0-9])", "<name>", text, flags=re.I)
    text = re.sub(r"[\w.%+-]+@[\w.-]+\.[A-Za-z]{2,}", "<email>", text)
    text = re.sub(r"(?i)\b(TGC|ticket|token|cookie|password)\b\S*\s*[=:]\s*\S+", r"\1=<hidden>", text)
    return re.sub(r"(https?://[^/\s\"]+)[^\s\"]*", r"\1/...", text)


def keep(name, text):
    if text.strip():
        with open(os.path.join(OUT, name), "w") as f:
            f.write(hide(text))


def read(path, last=200000):
    try:
        with open(path, "rb") as f:
            f.seek(max(0, os.path.getsize(path) - last))
            data = f.read()
    except OSError:
        return ""
    return data.decode("utf-16" if data[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8", "replace").replace("\r", "")


def tail(text, lines):
    return "\n".join(text.splitlines()[-lines:])


def left_behind(prefix, since):
    """What SOLIDWORKS and macOS wrote down themselves."""
    for folder in ROAMING:
        for name in ("swxJRNL.swj", "swxJRNL.BAK", "SolidWorksPerformance.log"):
            path = os.path.join(folder, name)
            if os.path.isfile(path):
                when = time.strftime("%m-%d %H:%M:%S", time.localtime(os.path.getmtime(path)))
                keep(prefix + "-" + name + ".txt", "written " + when + "\n" + tail(read(path), 250))
    reports = [p for p in glob.glob(HOME + "/Library/Logs/DiagnosticReports/*") if os.path.isfile(p) and os.path.getmtime(p) > since
               and re.search(r"wine|sldworks|solidworks|\.exe", os.path.basename(p) + read(p)[:3000], re.I)]
    for i, path in enumerate(sorted(reports, key=os.path.getmtime)[-2:]):
        with open(path, errors="replace") as f:
            keep("%s-macos-report-%d.txt" % (prefix, i + 1), os.path.basename(path) + "\n" + f.read()[:300000])


def cad():
    for line in output("ps", "-axo", "pid=,args=").splitlines():
        fields = line.split(None, 1)
        # A command line of Windows, and the program itself: not CATSTART, which has the name in its options.
        if len(fields) == 2 and re.match(r"([a-z]:\\|/).*?sldworks\.exe\b", fields[1], re.I) and not re.search(r"catstart|crash\.py", fields[1], re.I):
            return int(fields[0])
    return None


def exceptions():
    """The errors in SOLIDWORKS' process, with the DLL each one happened in."""
    line = re.compile(r"^\s*(\d+\.\d+):([0-9a-f]+):([0-9a-f]+):(\w+):(\w+):(\S+) (.*)")
    entries, pid = [], None
    with open(LOG, errors="replace") as f:
        for raw in f:
            m = line.match(raw)
            if m:
                entries.append(m.groups())
                if m.group(5) == "loaddll" and re.search(r'Loaded L".*\\sldworks\.exe"', m.group(7), re.I):
                    pid = m.group(2)
            elif re.search(r"wine:|Unhandled|0x[0-9a-f]{8}|^\s+at |Exception", raw):
                entries.append(("", "", "", "text", "", "", raw.rstrip()))
    if pid is None:
        return "SOLIDWORKS is not in the log", ""
    first = next(float(e[0]) for e in entries if e[1] == pid)
    bases, names, found, notes, counts = [], {}, [], [], collections.Counter()

    def place(address):
        i = bisect.bisect_right(bases, address) - 1
        if i < 0 or address - bases[i] > 0x8000000:
            return "%x, in no DLL (code that .NET made, or nothing)" % address
        return "%s+%x" % (names[bases[i]], address - bases[i])

    for at, process, thread, kind, channel, what, text in entries:
        if kind == "text":
            notes.append(text)
            continue
        if process != pid:
            continue
        clock = "%9.3f thread %s" % (float(at) - first, thread)
        if channel == "loaddll":
            m = re.match(r'(Loaded|Unloaded) (?:module )?L"([^"]*)"(?: at | : )?(?:0x)?([0-9A-Fa-f]+)?', text)
            if m and m.group(1) == "Loaded" and m.group(3):
                base = int(m.group(3), 16)
                if base not in names:
                    bisect.insort(bases, base)
                names[base] = m.group(2).replace("\\\\", "\\").rsplit("\\", 1)[-1]
        elif channel == "seh":
            m = re.match(r"code=([0-9a-f]+) \((\w+)\) flags=\w+ addr=(?:0x)?([0-9A-Fa-f]+)", text)
            if m:
                where = place(int(m.group(3), 16))
                counts[m.group(1) + " " + m.group(2) + " at " + where] += 1
                found.append([clock + "  " + m.group(1) + " " + m.group(2) + "  at " + where])
            elif found and len(found[-1]) < 16 and thread == found[-1][0].split("thread ")[1].split(" ")[0] and re.match(r"\s*(info\[|r[a-z0-9]+=|rip)", text):
                found[-1].append("              " + text.strip())
                m = re.match(r"\s*info\[(\d)\]=(?:0x)?([0-9A-Fa-f]+)", text)
            if kind != "trace" and not m:
                notes.append(clock + "  " + kind + ":" + what + " " + text)
        elif kind in ("err", "fixme", "warn"):
            notes.append(clock + "  " + kind + ":" + channel + ":" + what + " " + text)
    total = "\n".join("%6d x %s" % (n, name) for name, n in counts.most_common(40))
    last = "\n".join("\n".join(e) for e in found[-80:])
    return total + "\n\nThe last 80, oldest first\n" + last, "\n".join(notes[-600:])


print("Saving what the last session left behind...", flush=True)
left_behind("before", began - 86400)
keep("before-run-log.txt", tail(read(LOG), 60))
samples = [p for p in glob.glob("/private/tmp/swl-crash.*/sample.txt") if os.path.getmtime(p) > began - 86400]
if samples:
    keep("before-hang-sample.txt", read(max(samples, key=os.path.getmtime), 6000000))
subprocess.run(["open", "--env", "WINEDEBUG=-all,+timestamp,+pid,+loaddll,+seh,err+all,fixme+eventlog", APP], check=True)
print("\nSOLIDWORKS is opening. It may be slower than usual while this records.\n"
      "  1. Do what you did when it crashed.\n"
      "  2. This notices by itself when SOLIDWORKS is gone.\n"
      "  3. If it hangs or only shows an error window, leave it like that and press Return here.\n", flush=True)
pressed = os.path.join(sys.argv[4], "pressed")
listener = subprocess.Popen(["/bin/sh", "-c", 'read x < /dev/tty && touch "$1"', "sh", pressed], stderr=subprocess.DEVNULL)
pid, ended = None, "SOLIDWORKS closed"
while True:
    now = cad()
    if now and pid is None:
        pid = now
        print("SOLIDWORKS is running. Recording.", flush=True)
    if pid and not now:
        break
    if os.path.exists(pressed):
        ended = "Return was pressed, SOLIDWORKS was " + ("still there" if now else "not there")
        if now:
            print("Looking at what it is doing...", flush=True)
            path = os.path.join(sys.argv[4], "sample.txt")
            output("sample", str(now), "4", "-mayDie", "-file", path)
            keep("hang-sample.txt", read(path, 6000000))
        break
    time.sleep(0.5)
gone = time.time()
listener.terminate()
print("\n" + ended + ". Collecting...", flush=True)
time.sleep(8)  # macOS and SOLIDWORKS may still be writing their reports
shutil.copy(LOG, os.path.join(OUT, "whole-log-stays-on-this-mac.log"))
errors, notes = exceptions()
keep("exceptions.txt", errors)
keep("messages.txt", notes)
left_behind("after", began)
keep("log-end.txt", tail(read(LOG, 60000), 300))
print("What were you doing just before it went wrong? Type it on one line (or only press Return):")
try:
    with open("/dev/tty") as terminal:
        words = terminal.readline().strip()
except OSError:
    words = ""
fixed = os.path.isfile(HOME + "/Library/Application Support/swlauncher-mac/freeze/undo.sh")
version = [read(p).strip() for p in glob.glob(PREFIX + "/drive_c/GolfDimpleAddin/version.txt")]
keep("0-summary.txt", "swlauncher crash recording\n\nended     %s, after %d seconds\nthe user  %s\nmarkers   %s\nadd-in    %s\nfreeze fix %s\nmacOS     %s\nmemory    %s\n" % (
    ended, gone - began, words or "-", ", ".join(sorted(os.path.basename(p) + " " + read(p).strip() for p in glob.glob(KIT + "/.swlauncher-fixes*"))),
    ", ".join(version) or "no version file", "in" if fixed else "not in", output("sw_vers", "-productVersion").strip(), output("sysctl", "-n", "vm.swapusage").strip()))
files = sorted(glob.glob(OUT + "/*.txt"))
if GH:
    result = subprocess.run([GH, "gist", "create", "-d", "swlauncher crash", *files], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode == 0:
        sys.exit(print("\nSent to a secret page of your GitHub account: " + result.stdout.decode().strip().splitlines()[-1] + "\nTell Claude: done."))
    print("GitHub did not take it: " + result.stderr.decode("utf-8", "replace").strip()[:300])
text = "\n".join("===== " + os.path.basename(p) + "\n" + read(p, 12000) for p in files if not re.search("before-|sample", p))
subprocess.run(["pbcopy"], input=text[:60000].encode())
print("\nThe results are copied. Paste them to Claude with Command-V. All files are in\n" + OUT)
PYTHON
    exec caffeinate -di python3 "$work/crash.py" "$gh" "$kit" "$app" "$work"
}
main
