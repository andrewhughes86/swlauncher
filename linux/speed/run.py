#!/usr/bin/env python3
"""Measures SOLIDWORKS on this computer, to compare changes to Wine and to settings.

  python3 run.py --name NAME        measure; NAME says what is being tried, for example "as it is"
  python3 run.py --look             only look at what SOLIDWORKS is doing while it turns a part and while it idles
  python3 run.py --proton FOLDER    with another Wine (Proton) than the installed one
  python3 run.py --compare [A B]    show two results side by side; without names, the last two
  python3 run.py --list             the results so far

It opens SOLIDWORKS, builds a test part and an assembly of its own, turns them, saves, reopens, and quits SOLIDWORKS.
The work inside SOLIDWORKS is that of the Mac's test, mac/speed/Speed.cs. Results stay on this computer."""
import argparse, glob, hashlib, json, os, re, shutil, subprocess, sys, threading, time

HOME = os.path.expanduser("~")
SWL = os.environ.get("SWLAUNCHER_HOME") or os.path.join(os.environ.get("XDG_DATA_HOME") or HOME + "/.local/share", "swlauncher")
DRIVE = os.path.join(SWL, "prefix/pfx/drive_c")
RESULTS = os.path.join(SWL, "speed")
SOURCE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../mac/speed/Speed.cs")
CSC = r"C:\windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
TICK, PAGE = os.sysconf("SC_CLK_TCK"), os.sysconf("SC_PAGE_SIZE")
WORK = "swl-speed-%d" % time.time()


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read().decode("utf-8", "replace")
    except OSError:
        return ""


def output(*command):
    try:
        return subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=20).stdout.decode("utf-8", "replace").strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


def launcher():
    found = os.environ.get("SWLAUNCHER") or shutil.which("swlauncher") or HOME + "/.cargo/bin/swlauncher"
    if not os.access(found, os.X_OK):
        sys.exit("Stopped: swlauncher is not installed.")
    return found


def name_of(pid):
    """sldworks.exe, wineserver, ...: the Windows program of a process, else the name that Linux knows."""
    line = read("/proc/%s/cmdline" % pid)
    first = line.split("\0")[0]
    windows = re.search(r"([^\\/]+\.exe)$", first, re.I)
    if windows:
        job = re.search(r"--type=([a-z-]+)", line)
        return windows.group(1).lower() + (" " + job.group(1) if job else "")
    return read("/proc/%s/comm" % pid).strip().split("/")[0]  # kworker/0:1H-... changes its name all the time


def processes():
    """pid -> (name, processor seconds, memory in MB)."""
    found = {}
    for pid in filter(str.isdigit, os.listdir("/proc")):
        fields = read("/proc/%s/stat" % pid).rpartition(")")[2].split()
        if len(fields) > 21:
            found[pid] = (name_of(pid), (int(fields[11]) + int(fields[12])) / TICK, int(fields[21]) * PAGE >> 20)
    return found


def graphics(pid):
    """Seconds of work the graphics chip did for a process so far."""
    clients = {}
    for path in glob.glob("/proc/%s/fdinfo/*" % pid):
        text = read(path)
        client = re.search(r"^drm-client-id:\s*(\d+)", text, re.M)
        busy = re.search(r"^drm-engine-(?:render|gfx):\s*(\d+) ns", text, re.M)
        if client and busy:
            clients[client.group(1)] = int(busy.group(1)) / 1e9
    return sum(clients.values())


def cad():
    found = [(p[2], pid) for pid, p in processes().items() if p[0] == "sldworks.exe"]
    return max(found)[1] if found else None


def memory(field):
    found = re.search(r"^%s:\s*(\d+) kB" % field, read("/proc/meminfo"), re.M)
    return int(found.group(1)) >> 10 if found else 0


def swapped():
    """MB moved from and to swap since this computer started."""
    text = read("/proc/vmstat")
    return [int(re.search(r"^%s (\d+)" % f, text, re.M).group(1)) * PAGE >> 20 for f in ("pswpin", "pswpout")]


class Sampler(threading.Thread):
    def __init__(self):
        super().__init__(daemon=True)
        self.rows, self.running = [], True

    def run(self):
        while self.running:
            at, everything = time.time(), processes()
            cads = [(p[2], pid) for pid, p in everything.items() if p[0] == "sldworks.exe"]
            pid = max(cads)[1] if cads else None
            clock = re.findall(r"^cpu MHz\s*: ([\d.]+)", read("/proc/cpuinfo"), re.M)
            self.rows.append({"at": at, "cpu": {k: v[:2] for k, v in everything.items()}, "gpu": graphics(pid) if pid else None,
                              "memory": max(cads)[0] if cads else 0, "free": memory("MemAvailable"), "swap": swapped(),
                              "mhz": sum(map(float, clock)) / len(clock) if clock else 0})
            time.sleep(max(0.1, 1 - (time.time() - at)))

    def between(self, start, end):
        """Use from start to end, in percent of one processor core and of the graphics chip."""
        rows = [r for r in list(self.rows) if start - 1 <= r["at"] <= end + 1]
        if len(rows) < 2 or end - start < 2:
            return None
        a, b = rows[0], rows[-1]
        length, cpu = b["at"] - a["at"], {}
        for pid, (name, used) in b["cpu"].items():
            before = a["cpu"].get(pid)
            cpu[name] = cpu.get(name, 0) + max(0, used - (before[1] if before else 0))
        cpu = {n: round(100 * t / length) for n, t in sorted(cpu.items(), key=lambda x: -x[1]) if t / length > 0.02}
        return {"cpu": dict(list(cpu.items())[:7]), "gpu": round(100 * (b["gpu"] - a["gpu"]) / length) if a["gpu"] is not None and b["gpu"] is not None else None,
                "mhz": round(sum(r["mhz"] for r in rows) / len(rows)), "swap": [y - x for x, y in zip(a["swap"], b["swap"])]}


def wine(*command, **options):
    return subprocess.Popen([launcher(), "wine", *command], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, **options)


def build():
    """Compiles Speed.cs, once for each version of it."""
    folder = os.path.join(DRIVE, "swl-speed-tool")
    os.makedirs(folder, exist_ok=True)
    with open(SOURCE, "rb") as f:
        name = "speed-" + hashlib.sha256(f.read()).hexdigest()[:12]
    if not os.path.isfile(os.path.join(folder, name + ".exe")):
        for old in glob.glob(os.path.join(folder, "speed-*")):
            os.remove(old)
        shutil.copy(SOURCE, os.path.join(folder, name + ".cs"))
        place = "C:\\swl-speed-tool\\" + name
        text = wine(CSC, "/nologo", "/platform:x64", "/target:exe", "/out:" + place + ".exe", place + ".cs").communicate(timeout=300)[0]
        if not os.path.isfile(os.path.join(folder, name + ".exe")):
            sys.exit("Stopped: the test program could not be built.\n" + text.decode("utf-8", "replace"))
    return "C:\\swl-speed-tool\\" + name + ".exe"


def facts(proton):
    system = dict(re.findall(r'^(\w+)="?([^"\n]*)', read("/etc/os-release"), re.M))
    cpu = re.search(r"model name\s*: (.*)", read("/proc/cpuinfo"))
    supply = [read(p).strip() for p in glob.glob("/sys/class/power_supply/A*/online")]
    return {
        "computer": "%s, %d threads" % (cpu.group(1) if cpu else "?", os.cpu_count()),
        "graphics": "; ".join(re.findall(r"(?:VGA|3D|Display)[^:]*: (.*)", output("lspci"))),
        "system": "%s, Linux %s, %s" % (system.get("PRETTY_NAME", "?"), os.uname().release, os.environ.get("XDG_CURRENT_DESKTOP", "?")),
        "Wine": os.path.basename(proton.rstrip("/")) if proton else "the installed one",
        "swlauncher": output(launcher(), "--version"),
        "power": "plugged in" if "1" in supply else "on battery",
        "profile": output("system76-power", "profile").splitlines()[0] if shutil.which("system76-power") else output("powerprofilesctl", "get"),
        "memory": "%d MB, %d MB free before" % (memory("MemTotal"), memory("MemAvailable")),
        "swap used": "%d MB before" % (memory("SwapTotal") - memory("SwapFree")),
    }


def start(exe):
    clock = time.time()
    print("Opening SOLIDWORKS. Sign in if it asks...", flush=True)
    started = subprocess.run([launcher(), "run", "--no-wait"], stdin=subprocess.DEVNULL)
    if started.returncode or cad() is None:
        sys.exit("Stopped: SOLIDWORKS did not open.")
    window = time.time()
    waiting = wine(exe, "C:\\" + WORK, "ready")
    while waiting.poll() is None:
        if cad() is None:
            waiting.kill()
            sys.exit("Stopped: SOLIDWORKS closed while it was starting.")
        time.sleep(0.5)
    if waiting.returncode:
        sys.exit("Stopped: SOLIDWORKS did not become ready. It is still open.")
    return {"until its window (with any sign-in)": window - clock, "from then until it is ready": time.time() - window}


def work(exe, look, sampler, folder):
    steps, errors, values, begun = [], [], {}, {}
    p = wine(exe, "C:\\" + WORK, *(["look"] if look else []))
    for raw in p.stdout:
        fields = raw.decode("utf-8", "replace").strip().split("|")
        if fields[0] == "begin" and len(fields) == 3:
            begun[fields[1]] = time.time()
        elif fields[0] == "end" and len(fields) == 5:
            end = time.time()
            steps.append({"step": fields[1], "ms": float(fields[3]), "detail": fields[4], "start": begun.get(fields[1], end), "end": end})
            print("  %-34s %8.0f ms  %s" % (fields[1], float(fields[3]), fields[4]), flush=True)
        elif fields[0] == "error":
            errors.append(": ".join(fields[1:]))
            print("  ! " + errors[-1], flush=True)
        elif fields[0] == "look" and len(fields) == 3:
            with open(os.path.join(folder, "callers.txt"), "a") as f:
                f.write(fields[1] + ": " + fields[2] + "\n")
        elif fields[0] == "value" and len(fields) >= 3:
            values[fields[1]] = fields[2]
    if p.wait():
        errors.append("the test program ended with code %d" % p.returncode)
    time.sleep(1.5)
    for s in steps:
        s["use"] = sampler.between(s["start"], s["end"])
    return steps, errors, values


def summary(data):
    lines = ["SOLIDWORKS speed test on Linux: " + data["name"], ""]
    lines += ["%-12s %s" % pair for pair in {**data["facts"], **data["values"]}.items()]
    lines += ["", "Starting"] + ["  %-38s %6.1f s" % pair for pair in data["start"].items()]
    lines += ["", "Steps (processor and graphics in percent; 100 is one core)"]
    for s in data["steps"]:
        lines.append("  %-32s %8.0f ms  %s" % (s["step"], s["ms"], s["detail"]))
        if s["use"]:
            lines.append("      graphics %s%%  %d MHz  swap in/out %d/%d MB  %s" % (s["use"]["gpu"], s["use"]["mhz"], *s["use"]["swap"],
                         "  ".join("%s %d%%" % x for x in s["use"]["cpu"].items())))
    lines += ["", "SOLIDWORKS used at most %d MB of memory; at least %d MB stayed free" % (data["memory"], data["free"])]
    return "\n".join(lines + ["", "Problems"] + (["  " + e for e in data["errors"]] or ["  none"])) + "\n"


def results():
    found = []
    for path in sorted(glob.glob(RESULTS + "/*/data.json")):
        with open(path) as f:
            found.append(json.load(f))
    return found


def compare(names):
    found = [r for r in results() if not r["look"]]
    chosen = [next((r for r in reversed(found) if r["name"] == n), None) for n in names] if names else found[-2:]
    if len(chosen) != 2 or None in chosen:
        sys.exit("Stopped: there are no two such results. See --list.")
    a, b = chosen
    print("%-34s %14s %14s   change" % ("", a["name"][:14], b["name"][:14]))
    for key in ("power", "memory", "swap used"):
        if a["facts"][key] != b["facts"][key]:
            print("  different %s: %s / %s" % (key, a["facts"][key], b["facts"][key]))
    other = {s["step"]: s for s in b["steps"]}
    rows = [(k, 1000 * v, 1000 * b["start"][k], "", "") for k, v in a["start"].items() if k in b["start"]]
    rows += [(s["step"], s["ms"], other[s["step"]]["ms"], s["detail"], other[s["step"]]["detail"]) for s in a["steps"] if s["step"] in other]
    for name, x, y, one, two in rows:
        # A step of fixed length says how much it got done in its detail, the pictures per second.
        rate = [re.search(r"\bfps=([\d.]+)", d) for d in (one, two)]
        if all(rate):
            x, y = (float(r.group(1)) for r in rate)
            print("%-34s %12.1f/s %12.1f/s   %s" % (name[:34], x, y, "%.2f times as fast" % (y / x) if x else ""))
        elif x > 0 and not name.startswith("idle"):
            print("%-34s %11.0f ms %11.0f ms   %+.0f%%" % (name[:34], x, y, 100 * (y - x) / x))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--name", default="as it is")
    parser.add_argument("--look", action="store_true")
    parser.add_argument("--proton")
    parser.add_argument("--compare", nargs="*")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--build", action="store_true", help="only compile the test program")
    parser.add_argument("--yes", action="store_true", help="do not wait for Return")
    options = parser.parse_args()
    if options.list:
        for r in results():
            print("%s  %s%s" % (r["when"], r["name"], " (look)" if r["look"] else ""))
        return
    if options.compare is not None:
        return compare(options.compare)
    if not os.path.isdir(DRIVE):
        sys.exit("Stopped: SOLIDWORKS is not installed here by swlauncher.")
    if cad():
        sys.exit("Stopped: SOLIDWORKS is open. Save your work and quit it, then run this again.")
    if options.proton:
        os.environ["SWLAUNCHER_PROTON"] = os.path.abspath(options.proton)
    if options.build:
        return print(build())
    print("This opens SOLIDWORKS, works in new files of its own for about 5 to 15 minutes, and quits SOLIDWORKS.\n"
          "It first closes the programs that SOLIDWORKS leaves running in the background.\n"
          "Sign in if it asks; after that leave the mouse and keyboard alone. SOLIDWORKS must not be open on another computer.")
    free, plugged = memory("MemAvailable"), "1" in [read(p).strip() for p in glob.glob("/sys/class/power_supply/A*/online")]
    if free < 4000:
        print("Only %.1f GB of memory is free. Close Firefox and other large programs first, or this measures the memory." % (free / 1024))
    if not plugged:
        print("The computer runs on battery. Plug it in, or the processor may slow down.")
    if not options.yes:
        input("Press Return to start, or Control-C to stop. ")
    # Every run begins with nothing of SOLIDWORKS running: what was left may be of another Wine, and keeps the processor busy.
    stop = lambda: subprocess.run([launcher(), "stop"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    stop()
    exe = build()
    stop()
    when = time.strftime("%Y-%m-%d_%H.%M.%S")
    folder = os.path.join(RESULTS, when)
    os.makedirs(folder)
    data = {"name": options.name, "when": when, "look": options.look, "facts": facts(options.proton)}
    sampler = Sampler()
    try:
        data["start"] = start(exe)
        time.sleep(10)  # let the add-ins and the web panels settle
        print("SOLIDWORKS is ready. Leave the mouse and keyboard alone.", flush=True)
        sampler.start()
        time.sleep(1)
        data["steps"], data["errors"], data["values"] = work(exe, options.look, sampler, folder)
    finally:
        sampler.running = False
        shutil.rmtree(os.path.join(DRIVE, WORK), ignore_errors=True)
    data["memory"], data["free"] = max(r["memory"] for r in sampler.rows), min(r["free"] for r in sampler.rows)
    text = summary(data)
    for name, content in (("summary.txt", text), ("data.json", json.dumps(data, indent=1))):
        with open(os.path.join(folder, name), "w") as f:
            f.write(content)
    print("\n" + text + "\nSaved in " + folder)
    for _ in range(60):
        if cad() is None:
            return
        time.sleep(1)
    print("SOLIDWORKS is still open. Quit it yourself.")


try:
    main()
except KeyboardInterrupt:
    sys.exit("\nStopped.")
