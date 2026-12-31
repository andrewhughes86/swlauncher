"""Started by run.sh. Runs Speed.cs in SOLIDWORKS, watches the Mac meanwhile, writes and sends the results."""
import glob, hashlib, json, os, re, shutil, subprocess, sys, threading, time

env = os.environ
SOURCE = sys.argv[1]
PREFIX, VOL, KIT, APP = env["WINEPREFIX"], env["SWL_SPEED_VOL"], env["SWL_SPEED_KIT"], env["SWL_SPEED_APP"]
HOME = os.path.expanduser("~")
OUT = os.path.join(HOME, "Library/Application Support/swlauncher-mac/speed", time.strftime("%Y-%m-%d_%H.%M.%S"))
CSC = r"C:\windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
WORK = "swl-speed-%d" % time.time()
LOOK = env.get("SWL_SPEED_LOOK") == "1"
START = env.get("SWL_SPEED_START") == "1"
RUN_LOG = os.path.join(HOME, "Library/Logs/SolidWorksWine/main-runtime/solidworks-run.log")


def output(*command, timeout=30):
    try:
        return subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=timeout).stdout.decode("utf-8", "replace")
    except (OSError, subprocess.TimeoutExpired):
        return ""


def seconds(text):
    """ps prints processor time as [days-][hours:]minutes:seconds."""
    days, _, rest = text.rpartition("-")
    total = 0.0
    for part in rest.split(":"):
        total = total * 60 + float(part)
    return total + 86400 * int(days or 0)


def program(args):
    """The name of the program that a command line of ps starts."""
    windows = re.search(r"([^\\/]+?)\.exe", args, re.I)
    if windows and re.match(r"^[a-z]:\\|.*\bwine", args, re.I):
        # A browser has a process for each job, for example "renderer".
        job = re.search(r" --type=([a-z-]{1,20})\b", args)
        return windows.group(1).lower() + (" " + job.group(1) if job else "")
    return args.split(" -")[0].rsplit("/", 1)[-1].strip()


def processes():
    found = []
    for line in output("ps", "-axo", "pid=,rss=,time=,args=").splitlines():
        fields = line.split(None, 3)
        if len(fields) == 4:
            try:
                found.append((int(fields[0]), int(fields[1]), seconds(fields[2]), program(fields[3])))
            except ValueError:
                pass
    return found


def cad():
    found = [p for p in processes() if p[3] == "sldworks"]
    return max(found, key=lambda p: p[1])[0] if found else None


def browser():
    """The busiest process of the browser inside SOLIDWORKS, over one second."""
    before = {p[0]: p[2] for p in processes() if p[3].startswith("swcefsubproc")}
    time.sleep(1)
    used = [(p[2] - before[p[0]], p[0], p[3]) for p in processes() if p[0] in before]
    return max(used)[1:] if used else (None, None)


class Sampler(threading.Thread):
    """Once a second: processor time of each program, graphics use, memory of SOLIDWORKS."""
    def __init__(self):
        super().__init__(daemon=True)
        self.rows, self.running = [], True

    def run(self):
        while self.running:
            started = time.time()
            cpu, memory, pids = {}, 0, {}
            for pid, rss, used, name in processes():
                pids[pid] = (name, used)
                if name == "sldworks":
                    memory = max(memory, rss // 1024)
            busy = re.findall(r'"Device Utilization %"=(\d+)', output("ioreg", "-r", "-d", "1", "-w", "0", "-c", "IOAccelerator"))
            self.rows.append({"at": started, "cpu": pids, "gpu": max(map(int, busy)) if busy else None, "memory": memory})
            time.sleep(max(0.1, 1 - (time.time() - started)))

    def between(self, start, end):
        """Average use from start to end. Processor use is in percent of one core."""
        rows = [r for r in list(self.rows) if start - 1 <= r["at"] <= end + 1]
        inside = [r for r in rows if start <= r["at"] <= end + 0.5]
        if len(rows) < 2 or end - start < 2:
            return None
        first, last = rows[0], rows[-1]
        cpu = {}
        for pid, (name, used) in last["cpu"].items():
            before = first["cpu"].get(pid)
            cpu[name] = cpu.get(name, 0) + used - (before[1] if before and before[0] == name else 0 if before is None else used)
        length = last["at"] - first["at"]
        cpu = {n: round(100 * t / length) for n, t in sorted(cpu.items(), key=lambda x: -x[1]) if t / length > 0.02}
        gpu = [r["gpu"] for r in inside if r["gpu"] is not None]
        return {"cpu": dict(list(cpu.items())[:8]), "gpu": round(sum(gpu) / len(gpu)) if gpu else None}


NAMES = []


def hide(text):
    text = text.replace(HOME, "~")
    names = NAMES or [output("id", "-un"), output("id", "-F"), output("scutil", "--get", "LocalHostName"), output("scutil", "--get", "ComputerName")]
    NAMES[:] = names
    for name in names:
        name = name.strip()
        if len(name) > 2:
            if len(name) > 15:  # Windows programs see the first 15 letters of the computer's name
                text = re.sub(r"(?<![A-Za-z0-9])" + re.escape(name[:15]) + r"(?![A-Za-z0-9])", "<name>", text, flags=re.I)
            text = re.sub(r"(?<![A-Za-z0-9])" + re.escape(name) + r"(?![A-Za-z0-9])", "<name>", text, flags=re.I)
    return re.sub(r"[\w.%+-]+@[\w.-]+\.[A-Za-z]{2,}", "<email>", text)


def facts():
    def registry(name, file="user.reg"):
        try:
            with open(os.path.join(PREFIX, file), encoding="utf-8", errors="replace") as f:
                found = re.findall(r'^"%s"=(.*)$' % re.escape(name), f.read(), re.M)
            return ",".join(found) or "not set"
        except OSError:
            return "unknown"

    def first(pattern, text):
        found = re.search(pattern, text, re.M)
        return found.group(1).strip() if found else "unknown"
    screens = output("system_profiler", "SPDisplaysDataType")
    config = ""
    if os.path.isfile(os.path.join(KIT, "config.local.zsh")):
        with open(os.path.join(KIT, "config.local.zsh"), errors="replace") as f:
            # Never the account or the address of the platform.
            config = ", ".join(m for m in re.findall(r"^\s*export\s+(\w+=\S+)", f.read(), re.M) if not re.match("SW_TENANT|SW_REGISTRY", m))
    fixes = [open(p).read().strip() or os.path.basename(p) for p in glob.glob(os.path.join(KIT, ".swlauncher-fixes*"))]
    return {
        "Mac": output("sysctl", "-n", "hw.model").strip() + ", " + output("sysctl", "-n", "machdep.cpu.brand_string").strip(),
        "macOS": output("sw_vers", "-productVersion").strip(),
        "memory": "%d GB" % (int(output("sysctl", "-n", "hw.memsize").strip() or 0) >> 30),
        "swap": output("sysctl", "-n", "vm.swapusage").strip(),
        "screens": "; ".join(re.findall(r"(?:Resolution|UI Looks like): (.*)", screens)) or "unknown",
        "power": first(r"drawing from '(.*)'", output("pmset", "-g", "batt")) + ", low power mode " + first(r"lowpowermode\s+(\d)", output("pmset", "-g")),
        "heat": " / ".join(l.strip() for l in output("pmset", "-g", "therm").splitlines() if l.strip())[:200],
        "load before": output("sysctl", "-n", "vm.loadavg").strip(),
        "kit": open(os.path.join(KIT, ".swlauncher")).read().strip() if os.path.isfile(os.path.join(KIT, ".swlauncher")) else "unknown",
        "fixes": ", ".join(sorted(fixes)) or "none",
        "Retina": registry("RetinaMode"), "dots per inch": registry("LogPixels"),
        "settings": config or "none",
    }


def wine(*command, timeout=60):
    return subprocess.run(["wine", *command], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)


def build():
    """Compiles Speed.cs once for each version of it."""
    tools = os.path.join(VOL, "tools")
    os.makedirs(tools, exist_ok=True)
    with open(SOURCE, "rb") as f:
        name = "swl-speed-" + hashlib.sha256(f.read()).hexdigest()[:12]
    exe = os.path.join(tools, name + ".exe")
    if not os.path.isfile(exe):
        for old in glob.glob(os.path.join(tools, "swl-speed-*")):
            os.remove(old)
        shutil.copy(SOURCE, os.path.join(tools, name + ".cs"))
        paths = [wine("winepath", "-w", os.path.join(tools, name + end)).stdout.decode().strip().splitlines()[-1] for end in (".exe", ".cs")]
        result = wine(CSC, "/nologo", "/platform:x64", "/target:exe", "/out:" + paths[0], paths[1], timeout=120)
        if not os.path.isfile(exe):
            sys.exit("Stopped: the test program could not be built.\n" + result.stdout.decode("utf-8", "replace"))
    return exe


def start():
    """Opens SOLIDWORKS and waits until it is ready. Returns the times that took."""
    clock = time.time()
    # In the start test Wine writes down when it loads each DLL and calls the network (names and sizes, not contents).
    extra = ["--env", "WINEDEBUG=-all,+timestamp,+pid,+loaddll,+winsock"] if START else []
    subprocess.run(["open", *extra, APP], check=True)
    print("Opening SOLIDWORKS. Sign in if it asks...", flush=True)
    while cad() is None:
        if time.time() - clock > 900:
            sys.exit("Stopped: SOLIDWORKS did not start within 15 minutes.")
        time.sleep(0.3 if START else 1)
    process = time.time()
    ready = os.path.join(VOL, "tools", "SwReady.exe")
    for _ in range(3):  # it waits up to five minutes
        if b"StartupProcessCompleted=True" in wine(ready, timeout=400).stdout:
            break
        if cad() is None:
            sys.exit("Stopped: SOLIDWORKS closed while it was starting.")
        time.sleep(2)
    else:
        sys.exit("Stopped: SOLIDWORKS did not become ready.")
    return {"until its program runs (with any sign-in)": process - clock, "from then until it is ready": time.time() - process}


class Starting(threading.Thread):
    """While SOLIDWORKS starts: when each Windows program appears, and what SOLIDWORKS does every few seconds."""
    def __init__(self, exe):
        super().__init__(daemon=True)
        self.exe, self.clock, self.running = exe, time.time(), True
        self.programs, self.profiles, self.modules, self.jobs = [], [], [], []

    def run(self):
        # A new program first shows up as a copy of the one that starts it, so go by number and name.
        known, began, next_look = {(p[0], p[3]) for p in processes()}, None, 0
        while self.running:
            now = time.time() - self.clock
            for line in output("ps", "-axo", "pid=,args=").splitlines():
                fields = line.split(None, 1)
                if len(fields) == 2 and fields[0].isdigit() and re.search(r"\.exe", fields[1], re.I):
                    name = program(fields[1])
                    if (int(fields[0]), name) not in known and not re.match("swready|swl-speed", name):
                        self.programs.append((now, name))
                    known.add((int(fields[0]), name))
            pid = cad()
            if pid and began is None:
                began = now
                self.jobs.append(threading.Thread(target=self.sample, args=(pid,), daemon=True))
                self.jobs[-1].start()
            if began is not None and now - began > (10, 15, 19, 23, 28, 45, 9999)[next_look]:
                next_look += 1
                self.jobs.append(threading.Thread(target=self.inspect, args=(now - began,), daemon=True))
                self.jobs[-1].start()
            time.sleep(0.25)

    def sample(self, pid):
        began = time.time()
        for i in range(12):
            if not self.running:
                break
            name = "starting, second %02d" % (time.time() - began)
            path = os.path.join(OUT, "profile-" + re.sub(r"\W+", "-", name) + ".txt")
            output("sample", str(pid), "5", "5", "-mayDie", "-file", path)
            self.profiles.append((name, path))

    def inspect(self, second):
        try:
            text = wine(self.exe, "x", "inspect", "sldworks", timeout=40).stdout.decode("utf-8", "replace")
        except subprocess.TimeoutExpired:
            return
        with open(os.path.join(OUT, "callers.txt"), "a") as f:
            for line in text.splitlines():
                fields = line.strip().split("|")
                if fields[0] == "look" and len(fields) == 3:
                    f.write(hide("second %d: %s" % (second, fields[2])) + "\n")

    def stop(self):
        self.running = False
        for job in self.jobs:
            job.join(45)


def loads():
    """When SOLIDWORKS loaded each DLL, from Wine's log. Files outside Windows and the program are not named."""
    try:
        with open(RUN_LOG, errors="replace") as f:
            found = re.findall(r'^\s*(\d+\.\d+):([0-9a-f]+):[0-9a-f:]*trace:loaddll:\S+ (Loaded|Unloaded) L"([^"]*)"', f.read(), re.M)
    except OSError:
        return [], ["no log"]
    cads = [p for _, p, what, path in found if what == "Loaded" and path.lower().endswith("sldworks.exe")]
    if not cads:
        return [], ["SOLIDWORKS is not in the log (%d lines about DLLs)" % len(found)]
    rows, first = [], None
    for at, pid, what, path in found:
        if pid != cads[-1]:
            continue
        first = float(at) if first is None else first
        path = path.replace("\\\\", "\\")
        ours = re.search(r"\\windows\\|\\Dassault Systemes\\|\\Common Files\\|\\SOLIDWORKS", path, re.I)
        rows.append((float(at) - first, what, path.rsplit("\\", 1)[-1] if ours else "(another file)"))
    lines = ["%8.2f %s %s" % r for r in rows]
    gaps = ["  %6.1f s to %6.1f s   %-28s then %s" % (a[0], b[0], a[2], b[2]) for a, b in zip(rows, rows[1:]) if b[0] - a[0] > 0.4]
    return lines, ["%d DLLs; pauses of more than 0.4 s between them (from the start of its program):" % len(rows)] + gaps


def network():
    """What SOLIDWORKS asked from the internet while it started and how long each call took. Server names only:
    no addresses, and long numbers in a name (they can be an account) become N."""
    line = re.compile(r"^\s*(\d+\.\d+):([0-9a-f]+):([0-9a-f]+):trace:(loaddll|winsock):(\S+) (.*)")
    try:
        with open(RUN_LOG, errors="replace") as f:
            found = [m.groups() for m in map(line.match, f) if m]
    except OSError:
        return [], ["no log"]
    cads = [e[1] for e in found if e[3] == "loaddll" and re.search(r'Loaded L".*sldworks\.exe"', e[5], re.I)]
    if not cads:
        return [], ["SOLIDWORKS is not in the log"]
    found = [e for e in found if e[1] == cads[-1]]
    first, starting = float(found[0][0]), found[0][2]
    calls = {}
    for at, _, thread, channel, what, text in found:
        if channel == "winsock":
            calls.setdefault(thread, []).append((float(at) - first, what, text))
    # Which name an address belongs to, from the answers to the lookups.
    names, sockets, rows, total = {}, {}, [], {}
    for events in calls.values():
        asked = None
        for _, what, text in events:
            m = re.search(r'\b(?:node|nodename|name) L?"([^"]+)"', text)
            if m and "addrinfo" in what.lower():
                asked = m.group(1)
            m = re.search(r"=> .*address ([0-9a-fA-F.:]+)", text)
            if m and asked:
                names[m.group(1)] = asked
    ordered = sorted((at, thread, i) for thread, events in calls.items() for i, (at, _, _) in enumerate(events))
    for at, thread, i in ordered:
        events = calls[thread]
        _, what, text = events[i]
        if text.startswith("=>"):
            continue
        took = events[i + 1][0] - at if i + 1 < len(events) else 0
        socket = re.search(r"socket (0x[0-9a-f]+|0)", text)
        address = re.search(r"family (\w+), address ([0-9a-fA-F.:]+), port (\d+)", text)
        name = re.search(r'\b(?:node|nodename|name) L?"([^"]+)"', text)
        lookup = "addrinfo" in what.lower() and name
        connect = "connect" in what.lower() and address
        if lookup:
            where = name.group(1)
        elif connect:
            family, ip, port = address.groups()
            where = "%s %s port %s" % (names.get(ip, "this Mac" if ip in ("127.0.0.1", "::1") else "an address without a name"), "IPv6" if family == "AF_INET6" else "IPv4", port)
            if socket:
                sockets[socket.group(1)] = where
        else:
            where = sockets.get(socket.group(1), "") if socket else ""
        where = re.sub(r"\d{5,}", "N", where)
        if lookup or connect or took > 0.25:
            rows.append("%8.2f  %-15s %-28s %6.2f s  %s" % (at, "starting thread" if thread == starting else "thread " + thread, what, took, where))
        if thread == starting:
            count, seconds = total.get((what, where), (0, 0))
            total[what, where] = count + 1, seconds + took
    top = ["  %6.1f s  %4d x %-24s %s" % (seconds, count, what, where) for (what, where), (count, seconds) in sorted(total.items(), key=lambda t: -t[1][1])[:25]]
    return rows, ["%d network calls; the starting thread, time from each call to its next one:" % sum(map(len, calls.values()))] + top


def work(exe, sampler):
    """Runs the test program and follows its lines."""
    steps, errors, values, samples, begun = [], [], {}, [], {}
    modules, profiles, threads, helpers = [], [], {}, []
    seen = os.path.join(OUT, "callers.txt")

    def look_at_browser():
        pid, name = browser()
        if pid:
            path = os.path.join(OUT, "profile-browser.txt")
            profiles.append((name, path))
            before = thread_times(pid)
            output("sample", str(pid), "4", "-mayDie", "-file", path)
            after = thread_times(pid)
            used = [(b - (before[i] if i < len(before) else 0), i) for i, b in enumerate(after)]
            threads[name] = [[i, round(100 * t / 5)] for t, i in sorted(used, reverse=True)[:12]]
    p = subprocess.Popen(["wine", exe, "C:\\" + WORK] + (["look"] if LOOK else ["start"] if START else []), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    for raw in p.stdout:
        fields = raw.decode("utf-8", "replace").strip().split("|")
        if fields[0] == "begin" and len(fields) == 3:
            begun[fields[1]] = time.time()
            if fields[1].startswith("profile "):
                path = os.path.join(OUT, re.sub(r"\W+", "-", fields[1]) + ".txt")
                if LOOK and fields[1] == "profile idle, part open":
                    helper = threading.Thread(target=look_at_browser, daemon=True)
                    helper.start()
                    helpers.append(helper)
                pid = cad()
                if pid:
                    profiles.append((fields[1], path))
                    threads[fields[1]] = thread_times(pid)
                    # Start after the first turns, end before the last.
                    samples.append(subprocess.Popen("sleep 1; exec sample %d 5 -mayDie -file '%s'" % (pid, path), shell=True,
                                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        elif fields[0] == "end" and len(fields) == 5:
            name, end = fields[1], time.time()
            if name in threads:
                before, after = threads[name], thread_times(cad())
                used = [(b - (before[i] if i < len(before) else 0), i) for i, b in enumerate(after)]
                threads[name] = [[i, round(100 * t / (end - begun[name]))] for t, i in sorted(used, reverse=True)[:12]]
            steps.append({"step": name, "ms": float(fields[3]), "detail": fields[4], "start": begun.get(name, end), "end": end})
            print("  %-34s %8.0f ms  %s" % (name, float(fields[3]), fields[4]), flush=True)
        elif fields[0] == "error":
            errors.append(": ".join(fields[1:]))
            print("  ! " + errors[-1], flush=True)
        elif fields[0] == "look" and len(fields) == 3:
            with open(seen, "a") as f:
                f.write(hide(fields[1] + ": " + fields[2]) + "\n")
        elif fields[0] == "module" and len(fields) == 4:
            modules.append((int(fields[1], 16), int(fields[2], 16), fields[3]))
        elif fields[0] == "value" and len(fields) >= 3:
            values[fields[1]] = fields[2]
    code = p.wait()
    for h in helpers:
        h.join(60)
    for s in samples:
        try:
            s.wait(60)
        except subprocess.TimeoutExpired:
            s.kill()
    time.sleep(1.2)
    for s in steps:
        s["use"] = sampler.between(s["start"], s["end"])
    if code:
        errors.append("the test program ended with code %d" % code)
    return steps, errors, values, modules, profiles, threads


def thread_times(pid):
    """Processor seconds of each thread, in the order in which sample lists them."""
    times = []
    for line in output("ps", "-M", "-p", str(pid)).splitlines()[1:]:
        found = re.findall(r"\b(\d+:\d\d\.\d\d)\b", line)
        if len(found) >= 2:
            times.append(seconds(found[0]) + seconds(found[1]))
    return times


def quit_time():
    started = time.time()
    while cad() is not None:
        if time.time() - started > 90:
            return None
        time.sleep(0.5)
    return time.time() - started


def fold(path, modules):
    """Rewrites a profile as one line for each stack: count, thread, frames from the outside in. Frames that repeat
    are written once, and code addresses get the name of their DLL. Returns the most frequent code for the summary."""
    modules = sorted(modules)

    def frame(text):
        address = re.search(r"\[0x([0-9a-f]+)", text)
        address = int(address.group(1), 16) if address else 0
        if text.startswith("???") or text.startswith("0x"):
            for start, length, name in modules:
                if start <= address < start + length:
                    return "%s+%x" % (name, address - start)
            place = re.search(r"\(in ([^)]*)\)", text)
            return "%s@%x" % (place.group(1).replace("<unknown binary>", "?") if place else "?", address)
        return re.sub(r"\s+(\+ .*)?\[0x.*|\s+load address.*", "", text).replace("  (in ", " (")

    stacks, thread, stack, order = {}, None, [], 0

    def flush(depth):
        """Frames that end here: what their callees did not use is their own."""
        while stack and stack[-1][0] >= depth:
            _, count, inside, _ = stack[-1]
            if count > inside:
                names = []
                for part in stack:
                    if not names or names[-1] != part[3]:
                        names.append(part[3])
                key = (thread, ";".join(names))
                stacks[key] = stacks.get(key, 0) + count - inside
            stack.pop()

    with open(path, errors="replace") as f:
        for line in f:
            if line.startswith("Total number") or line.startswith("Binary Images"):
                break
            head = re.match(r"^    (\d+) Thread_\S+(.*)", line)
            if head:
                flush(0)
                thread, order = "%d%s" % (order, head.group(2).strip()[:40]), order + 1
                continue
            found = re.match(r"^([ +!:|]*)(\d+) (.*)$", line)
            if found and thread is not None:
                depth, count = len(found.group(1)), int(found.group(2))
                flush(depth)
                if stack:
                    stack[-1][2] += count
                stack.append([depth, count, 0, frame(found.group(3))])
        flush(0)
    with open(path, "w") as f:
        for (name, frames), count in sorted(stacks.items(), key=lambda x: -x[1]):
            f.write("%d [%s] %s\n" % (count, name, frames))
    leaves = {}
    for (name, frames), count in stacks.items():
        parts = [re.sub(r"[+@].*", "", p) for p in frames.split(";")[-3:]]
        key = "[%s] %s" % (name, " < ".join(reversed(parts)))
        leaves[key] = leaves.get(key, 0) + count
    return "\n".join("%6d %s" % (c, n[:200]) for n, c in sorted(leaves.items(), key=lambda x: -x[1])[:60])


def summary(data):
    lines = ["SOLIDWORKS speed test 2" + (", profiles only" if LOOK else ", start only" if START else ""), ""]
    lines += ["%-14s %s" % (k, v) for k, v in {**data["facts"], **data["values"]}.items()]
    lines += ["", "Starting"] + ["  %-42s %6.1f s" % (k, v) for k, v in data["start"].items()]
    lines.append("  %-42s %s" % ("quitting", "%6.1f s" % data["quit"] if data["quit"] is not None else "not within 90 s"))
    lines += ["", "Steps (processor: percent of one core)"]
    for s in data["steps"]:
        lines.append("  %-32s %8.0f ms  %s" % (s["step"], s["ms"], s["detail"]))
        if s["use"]:
            lines.append("      graphics %s%%  %s" % (s["use"]["gpu"], "  ".join("%s %d%%" % x for x in s["use"]["cpu"].items())))
    if START:
        lines += ["", "Programs (seconds after opening)"] + ["  %6.1f  %s" % p for p in data["programs"]]
        lines += ["", "Processor use from second to second (percent of one core)"]
        for a, b in zip(data["rows"], data["rows"][5:]):
            if data["rows"].index(a) % 5 == 0:
                lines.append("  %5.0f s  %s" % (a[0], "  ".join("%s %d%%" % x for x in b[1].items())))
        lines += ["", "What SOLIDWORKS loads"] + data["loads"]
        lines += ["", "What SOLIDWORKS asks from the internet"] + data["network"]
    if data["threads"]:
        lines += ["", "Busiest threads (number: percent of one core)"]
        lines += ["  %-32s %s" % (n, "  ".join("%d: %d%%" % tuple(t) for t in ts if t[1])) for n, ts in data["threads"].items()]
    lines += ["", "Memory of SOLIDWORKS: %d MB at most" % data["memory"], "swap after: " + data["swap after"]]
    lines += ["", "Problems"] + ["  " + e for e in data["errors"]] if data["errors"] else ["", "No problems"]
    return "\n".join(lines) + "\n"


def send(files, text):
    gh = env.get("SWL_SPEED_GH")
    if env.get("SWL_SPEED_KEEP") == "1":
        return
    if gh:
        result = subprocess.run([gh, "gist", "create", "-d", "swlauncher speed test", *files], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if result.returncode == 0:
            print("\nSent to " + result.stdout.decode().strip().splitlines()[-1] + "\nTell Claude: the speed test is done.")
            return
        print("\nGitHub did not take it: " + result.stderr.decode("utf-8", "replace").strip()[:300])
    subprocess.run(["pbcopy"], input=text[:60000].encode())
    print("\nThe results are copied. The page that opens is PUBLIC: read them, then paste with Command-V and submit.")
    if env.get("SWL_NO_OPEN") != "1":
        subprocess.run(["open", "https://github.com/andrewhughes86/swlauncher/issues/new?title=Speed%20test"])


def main():
    os.makedirs(OUT)
    data = {"facts": facts()}
    sampler = Sampler()
    starting = None
    try:
        if START:
            exe = build()
            # The Mac app has to start Wine itself, as it does for you.
            for option in ("-k", "-w"):
                output("wineserver", option, timeout=20)
            time.sleep(2)
            sampler.start()
            starting = Starting(exe)
            starting.start()
        data["start"] = start()
        if START:
            starting.stop()
            ends = [(r["at"], sampler.between(r["at"] - 5, r["at"])) for r in list(sampler.rows)]
            data["rows"] = [(at - starting.clock, use["cpu"]) for at, use in ends if use]
            data["programs"] = starting.programs
        exe = build()
        time.sleep(10)  # let the add-ins and the web panels settle
        print("SOLIDWORKS is ready. Leave the mouse and keyboard alone.", flush=True)
        if not START:
            sampler.start()
        data["steps"], data["errors"], data["values"], modules, profiles, data["threads"] = work(exe, sampler)
        data["quit"] = quit_time() if any(s["step"] == "ask SOLIDWORKS to quit" for s in data["steps"]) else None
    finally:
        sampler.running = False
        shutil.rmtree(os.path.join(PREFIX, "drive_c", WORK), ignore_errors=True)
    if data["quit"] is None:
        print("SOLIDWORKS is still open. Quit it yourself.")
    data["memory"] = max([r["memory"] for r in sampler.rows] or [0])
    data["swap after"] = output("sysctl", "-n", "vm.swapusage").strip()
    data["samples"] = [{"at": r["at"], "gpu": r["gpu"], "memory": r["memory"]} for r in sampler.rows]
    if START:
        profiles[:0] = starting.profiles
        lines, data["loads"] = loads()
        with open(os.path.join(OUT, "dlls.txt"), "w") as f:
            f.write(hide("\n".join(lines)) + "\n")
        lines, data["network"] = network()
        with open(os.path.join(OUT, "network.txt"), "w") as f:
            f.write(hide("\n".join(lines)) + "\n")
    tops = ""
    for name, path in profiles:
        if os.path.isfile(path):
            tops += "\n===== " + name + "\n" + hide(fold(path, modules)) + "\n"
            with open(path, errors="replace") as f:
                content = hide(f.read())
            with open(path, "w") as f:
                f.write(content)
    text = hide(summary(data))
    files = [os.path.join(OUT, "summary.txt"), os.path.join(OUT, "data.json")]
    for path, content in zip(files, (text, hide(json.dumps(data, indent=1)))):
        with open(path, "w") as f:
            f.write(content)
    files += glob.glob(os.path.join(OUT, "callers.txt")) + glob.glob(os.path.join(OUT, "dlls.txt")) + glob.glob(os.path.join(OUT, "network.txt"))
    files += [path for _, path in profiles if os.path.isfile(path)]
    print("\n" + text + "\nSaved in " + OUT)
    send(files, text + tops)


main()
