import bisect, collections, ctypes, glob, os, re, shutil, subprocess, sys, threading, time

# record.py GH KIT APP WORK: run by "install.sh record". Opens SOLIDWORKS with Wine's error log on, writes down what happens
# around each click (watch.exe) until the user says that it went wrong, and sends it to a secret gist of their own account.
GH, KIT, APP, WORK = sys.argv[1:5]
HOME, PREFIX = os.path.expanduser("~"), os.environ["WINEPREFIX"]
LOG = os.path.join(HOME, "Library/Logs/SolidWorksWine/main-runtime/solidworks-run.log")
OUT = os.path.join(HOME, "Library/Application Support/swlauncher-mac/problems", time.strftime("%Y-%m-%d_%H.%M.%S"))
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
        if len(fields) == 2 and re.match(r"([a-z]:\\|/).*?sldworks\.exe\b", fields[1], re.I) and not re.search(r"catstart|record\.py", fields[1], re.I):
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



SIGNAL = os.path.join(HOME, "Library/Application Support/swlauncher-mac/recording")  # the app writes "wrong" or "cancel"


def log_after(seconds):
    """Wine's log of all programs from the first click on, without the registers."""
    lines = []
    with open(LOG, errors="replace") as f:
        for line in f:
            m = re.match(r"\s*(\d+\.\d+):", line)
            if m and float(m.group(1)) >= seconds and not re.search(r":seh:\w+\s+(r[a-z0-9]+=|rip|xmm)", line):
                lines.append(line.rstrip()[:400])
    if len(lines) > 16000:
        lines = lines[:8000] + ["... %d lines left out ..." % (len(lines) - 16000)] + lines[-8000:]
    return "\n".join(lines)


SHORTCUTS, DONE = [], threading.Event()
LETTERS = dict(zip((0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6), "ABCDEFGHIJKLMNOPQRSTUVWXYZ"))


def watch_keyboard():
    """Shortcuts as the Mac sees them, on the clock that Wine uses. Keys are only looked at while Command, Control or Option is down."""
    try:
        quartz = ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
        flags_of, key_of = quartz.CGEventSourceFlagsState, quartz.CGEventSourceKeyState
        flags_of.argtypes, flags_of.restype = [ctypes.c_int32], ctypes.c_uint64
        key_of.argtypes, key_of.restype = [ctypes.c_int32, ctypes.c_uint16], ctypes.c_bool
    except (OSError, AttributeError) as e:
        SHORTCUTS.append("the keyboard could not be watched: %s" % e)
        return
    names, before, down = ((1 << 20, "Command"), (1 << 18, "Control"), (1 << 19, "Option"), (1 << 17, "Shift")), 0, set()

    def note(text):
        SHORTCUTS.append("%.3f %s" % (time.clock_gettime(time.CLOCK_MONOTONIC_RAW), text))

    while not DONE.wait(0.004):
        flags = flags_of(0)  # of all programs in this session
        held = "+".join(name for bit, name in names if flags & bit)
        if flags & (7 << 18) or before & (7 << 18):
            if (flags ^ before) & (15 << 17):
                note("held: " + (held or "nothing"))
        before = flags
        for code in range(54) if flags & (7 << 18) else list(down):
            now = key_of(0, code)
            if now != (code in down):
                (down.add if now else down.discard)(code)
                note("%s+%s %s" % (held, LETTERS.get(code, "key %d" % code), "down" if now else "up"))


began = time.time()
threading.Thread(target=watch_keyboard, daemon=True).start()
subprocess.run(["open", "--env", "WINEDEBUG=-all,+timestamp,+pid,+loaddll,+seh,err+all,fixme+all", APP], check=True)
watch_path, watcher, pid, seen = os.path.join(WORK, "watch.txt"), None, None, None
clicked = ""
while not clicked:
    clicked = read(SIGNAL).strip()
    now = cad()
    if now and pid is None:
        pid, seen = now, time.time()
    if pid and watcher is None and time.time() - seen > 5:
        watcher = subprocess.Popen(["wine", os.path.join(WORK, "watch.exe"), "sldworks.exe"], stdin=subprocess.PIPE, stdout=open(watch_path, "wb"),
                                   stderr=subprocess.DEVNULL, env=dict(os.environ, WINEDEBUG="-all"))
    if pid and not now:
        break
    time.sleep(0.5)
if not clicked:
    ended = "SOLIDWORKS closed by itself"
elif clicked != "wrong":
    if watcher:
        watcher.kill()
    sys.exit(print("Nothing was recorded."))
else:
    ended = "the user said that it went wrong"
DONE.set()
print("Collecting", flush=True)
if watcher:
    try:
        watcher.communicate(b"\n", timeout=40)
    except (subprocess.TimeoutExpired, BrokenPipeError):
        watcher.kill()
now = cad()
if now:
    path = os.path.join(WORK, "sample.txt")
    output("sample", str(now), "3", "-mayDie", "-file", path)
    keep("sample.txt", read(path, 4000000))
watched = read(watch_path, 6000000)
keep("clicks.txt", watched)
keep("mac-shortcuts.txt", "\n".join(SHORTCUTS[-5000:]) or "none")
first = re.search(r"^(\d+\.\d+) MOUSE DOWN", watched, re.M) or re.search(r"^(\d+\.\d+) watching", watched, re.M)
shutil.copy(LOG, os.path.join(OUT, "whole-log-stays-on-this-mac.log"))
errors, notes = exceptions()
keep("exceptions.txt", errors)
keep("messages.txt", notes)
keep("log-after-first-click.txt", log_after(float(first.group(1)) if first else 0))
left_behind("after", began)
keep("processes.txt", "\n".join(line[:300] for line in output("ps", "-axo", "pid=,ppid=,stat=,%cpu=,etime=,args=").splitlines()
                                if re.search(r"[A-Za-z]:\\|wineserver", line)))
keep("0-summary.txt", "swlauncher problem recording\n\nended     %s, after %d seconds\nmarkers   %s\nmacOS     %s\n" % (
    ended, time.time() - began,
    ", ".join(sorted(os.path.basename(p) + " " + read(p).strip() for p in glob.glob(KIT + "/.swlauncher-fixes*"))), output("sw_vers", "-productVersion").strip()))
files = sorted(glob.glob(OUT + "/*.txt"))
if GH:
    result = subprocess.run([GH, "gist", "create", "-d", "swlauncher problem", *files], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode == 0:
        sys.exit(print("The recording is on a secret page of your GitHub account, at gist.github.com."))
subprocess.run(["open", OUT])
print("The recording was not sent to GitHub. The files are in the folder that just opened.")
