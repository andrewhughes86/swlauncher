// Does a fixed set of work in the open SOLIDWORKS and prints how long each step took. run.py reads the lines:
//   begin|STEP|epoch ms       end|STEP|epoch ms|ms|detail       error|STEP|message       value|NAME|text
// Its files are its own, in the new folder given as the first argument. Uses late binding, because
// GetTypeInfo fails under Wine.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

class Speed
{
    delegate bool EnumProc(IntPtr window, IntPtr parameter);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, IntPtr parameter);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, EnumProc callback, IntPtr parameter);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr window, StringBuilder text, int count);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int InternalGetWindowText(IntPtr window, StringBuilder text, int count);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeoutW(IntPtr window, uint message, IntPtr a, IntPtr b, uint flags, uint milliseconds, out IntPtr result);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Module32FirstW(IntPtr snapshot, ref Module module);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Module32NextW(IntPtr snapshot, ref Module module);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Module
    {
        public uint size, id, pid, usage, processUsage; public IntPtr start; public uint length; public IntPtr handle;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string path;
    }
    [DllImport("kernel32.dll")] static extern bool Thread32First(IntPtr snapshot, ref ThreadEntry entry);
    [DllImport("kernel32.dll")] static extern bool Thread32Next(IntPtr snapshot, ref ThreadEntry entry);
    [DllImport("kernel32.dll")] static extern IntPtr OpenThread(uint access, bool inherit, uint id);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint id);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll")] static extern int SuspendThread(IntPtr thread);
    [DllImport("kernel32.dll")] static extern int ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll")] static extern bool GetThreadContext(IntPtr thread, IntPtr context);
    [DllImport("kernel32.dll")] static extern bool ReadProcessMemory(IntPtr process, IntPtr address, byte[] data, IntPtr size, out IntPtr read);
    [DllImport("ntdll.dll")] static extern int NtQueryInformationThread(IntPtr thread, int what, out IntPtr value, int size, IntPtr unused);
    [StructLayout(LayoutKind.Sequential)] struct ThreadEntry { public uint size, usage, id, pid; public int priority, delta; public uint flags; }
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int left, top, right, bottom; }

    static readonly DateTime epoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);
    static readonly DispatchWrapper nothing = new DispatchWrapper(null);
    static readonly object gate = new object();
    static string step;
    static DateTime stepStarted;
    static object sw;
    static int failed;

    static void Say(string line) { lock (gate) { Console.WriteLine(line); Console.Out.Flush(); } }
    static long Now() { return (long)(DateTime.UtcNow - epoch).TotalMilliseconds; }
    static string N(double value) { return value.ToString("0.0", CultureInfo.InvariantCulture); }
    static string Clean(string text) { return text.Replace('|', '/').Replace('\r', ' ').Replace('\n', ' '); }

    static object Invoke(object target, string name, BindingFlags kind, object[] args)
    {
        if (target == null) throw new Exception(name + ": nothing to call it on");
        Stopwatch waited = Stopwatch.StartNew();
        while (true)
        {
            try { return target.GetType().InvokeMember(name, kind, null, target, args); }
            catch (Exception e)
            {
                while (e.InnerException != null) e = e.InnerException;
                COMException com = e as COMException;
                // SOLIDWORKS is busy: call rejected, or retry later.
                bool busy = com != null && (com.ErrorCode == unchecked((int)0x80010001) || com.ErrorCode == unchecked((int)0x8001010a));
                if (!busy || waited.Elapsed.TotalSeconds > 60) throw new Exception(name + ": " + e.GetType().Name + " " + e.Message);
            }
            Thread.Sleep(20);
        }
    }
    static object Call(object target, string name, params object[] args) { return Invoke(target, name, BindingFlags.InvokeMethod, args); }
    static object Get(object target, string name) { return Invoke(target, name, BindingFlags.GetProperty, null); }
    static void Need(object result, string what)
    {
        if (result == null || (result is bool && !(bool)result)) throw new Exception(what + " did not work");
    }

    // One step. The action may return a detail to print. A failed step does not stop the test.
    static bool Step(string name, Func<string> action)
    {
        lock (gate) { step = name; stepStarted = DateTime.UtcNow; }
        Say("begin|" + name + "|" + Now());
        Stopwatch clock = Stopwatch.StartNew();
        string detail = null, error = null;
        try { detail = action(); }
        catch (Exception e) { error = Clean(e.Message); failed++; }
        double ms = clock.Elapsed.TotalMilliseconds;
        lock (gate) step = null;
        if (error != null) Say("error|" + name + "|" + error);
        Say("end|" + name + "|" + Now() + "|" + N(ms) + "|" + (error != null ? "failed" : detail ?? ""));
        return error == null;
    }

    static string Spread(List<double> times)
    {
        times.Sort();
        double sum = 0;
        foreach (double t in times) sum += t;
        return "n=" + times.Count + " average=" + N(sum / times.Count) + " median=" + N(times[times.Count / 2]) +
            " p95=" + N(times[Math.Min(times.Count - 1, times.Count * 95 / 100)]) + " worst=" + N(times[times.Count - 1]);
    }

    static string Repeat(int count, Action<int> action)
    {
        List<double> times = new List<double>();
        for (int i = 0; i < count; i++)
        {
            Stopwatch clock = Stopwatch.StartNew();
            action(i);
            times.Add(clock.Elapsed.TotalMilliseconds);
        }
        return Spread(times);
    }

    // Turns the view a little and redraws, as often as possible.
    static string Turn(object doc, double seconds)
    {
        object view = Get(doc, "ActiveView");
        List<double> frames = new List<double>();
        double rotate = 0;
        Stopwatch all = Stopwatch.StartNew();
        while (all.Elapsed.TotalSeconds < seconds)
        {
            Stopwatch clock = Stopwatch.StartNew();
            Call(view, "RotateAboutCenter", 0.03, 0.01);
            rotate += clock.Elapsed.TotalMilliseconds;
            Call(view, "GraphicsRedraw", nothing);
            frames.Add(clock.Elapsed.TotalMilliseconds);
        }
        double fps = frames.Count / all.Elapsed.TotalSeconds;
        return "fps=" + N(fps) + " turning=" + N(rotate / frames.Count) + " " + Spread(frames);
    }

    static uint Cad()
    {
        Process best = null;
        foreach (Process p in Process.GetProcessesByName("sldworks"))
            if (best == null || p.WorkingSet64 > best.WorkingSet64) best = p;
        return best == null ? 0 : (uint)best.Id;
    }

    // If a window of SOLIDWORKS waits for an answer, the step never ends. Say what is on the screen and stop.
    static void Watch()
    {
        while (true)
        {
            Thread.Sleep(1000);
            string name;
            lock (gate) name = step != null && (DateTime.UtcNow - stepStarted).TotalSeconds > 180 ? step : null;
            if (name == null) continue;
            uint cad = Cad();
            List<string> seen = new List<string>();
            EnumProc add = delegate(IntPtr w, IntPtr unused)
            {
                StringBuilder text = new StringBuilder(200);
                if (IsWindowVisible(w) && InternalGetWindowText(w, text, 200) > 0 && seen.Count < 60) seen.Add(Clean(text.ToString()));
                return true;
            };
            EnumWindows(delegate(IntPtr w, IntPtr unused)
            {
                uint pid;
                StringBuilder type = new StringBuilder(64);
                GetWindowThreadProcessId(w, out pid);
                GetClassNameW(w, type, 64);
                if (pid != cad || !IsWindowVisible(w)) return true;
                add(w, IntPtr.Zero);
                if (type.ToString() == "#32770") EnumChildWindows(w, add, IntPtr.Zero);
                return true;
            }, IntPtr.Zero);
            Say("error|" + name + "|no answer for 3 minutes. Windows: " + string.Join("; ", seen.ToArray()));
            Environment.Exit(3);
        }
    }

    // Where each DLL is, to find out later whose code a profile saw. Add-ins from elsewhere are not named.
    class Part { public long start, length; public string name; }
    static List<Part> parts = new List<Part>();

    static void Modules(uint pid)
    {
        parts.Clear();
        IntPtr snapshot = CreateToolhelp32Snapshot(8, pid);
        Module m = new Module();
        m.size = (uint)Marshal.SizeOf(typeof(Module));
        for (bool more = Module32FirstW(snapshot, ref m); more; more = Module32NextW(snapshot, ref m))
        {
            string path = m.path.ToLowerInvariant();
            bool known = path.StartsWith("c:\\windows\\") || path.Contains("\\dassault systemes\\") || path.Contains("\\common files\\") || path.Contains("\\microsoft");
            parts.Add(new Part { start = m.start.ToInt64(), length = m.length, name = known ? Clean(m.name) : "an add-in" });
            Say("module|" + m.start.ToInt64().ToString("x") + "|" + m.length.ToString("x") + "|" + (known ? Clean(m.name) : "an add-in"));
        }
    }

    static string Place(long address)
    {
        foreach (Part p in parts) if (address >= p.start && address < p.start + p.length) return p.name + "+" + (address - p.start).ToString("x");
        return null;
    }

    // Stops a thread for a moment to read where it is and its stack. Returns the code address, or 0.
    static long Peek(IntPtr process, IntPtr thread, IntPtr context, byte[] stack, out int length)
    {
        length = 0;
        if (SuspendThread(thread) < 0) return 0;
        long ip = 0;
        try
        {
            Marshal.WriteInt32(context, 0x30, 0x100001); // CONTEXT_CONTROL
            if (GetThreadContext(thread, context))
            {
                ip = Marshal.ReadInt64(context, 0xf8);
                long sp = Marshal.ReadInt64(context, 0x98);
                IntPtr read;
                if (stack != null && ReadProcessMemory(process, new IntPtr(sp), stack, new IntPtr(stack.Length), out read)) length = stack.Length;
                else if (stack != null)
                {
                    // The stack ends earlier. Read it page by page.
                    byte[] page = new byte[4096];
                    while (length < stack.Length)
                    {
                        int size = Math.Min(4096 - (int)((sp + length) & 4095), stack.Length - length);
                        if (!ReadProcessMemory(process, new IntPtr(sp + length), page, new IntPtr(size), out read)) break;
                        Array.Copy(page, 0, stack, length, size);
                        length += size;
                    }
                }
            }
        }
        finally { ResumeThread(thread); }
        return ip;
    }

    // Names the callers in the threads that are busy. macOS cannot follow the stacks of Windows code.
    // A value on the stack counts as a caller if it points into a DLL, just behind a call.
    static void Inspect(string when, uint pid)
    {
        IntPtr process = OpenProcess(0x0410, false, pid), memory = Marshal.AllocHGlobal(0x4d0 + 16);
        IntPtr context = new IntPtr((memory.ToInt64() + 15) & ~15L);
        for (int i = 0; i < 0x4d0; i += 8) Marshal.WriteInt64(context, i, 0);
        Dictionary<uint, IntPtr> threads = new Dictionary<uint, IntPtr>();
        IntPtr snapshot = CreateToolhelp32Snapshot(4, 0);
        ThreadEntry entry = new ThreadEntry();
        entry.size = (uint)Marshal.SizeOf(entry);
        for (bool more = Thread32First(snapshot, ref entry); more; more = Thread32Next(snapshot, ref entry))
            if (entry.pid == pid) { IntPtr h = OpenThread(0x4a, false, entry.id); if (h != IntPtr.Zero) threads[entry.id] = h; }
        CloseHandle(snapshot);
        // A waiting thread stays where it is.
        Dictionary<uint, int> moves = new Dictionary<uint, int>();
        Dictionary<uint, long> last = new Dictionary<uint, long>();
        int length;
        for (int round = 0; round < 8; round++)
        {
            foreach (KeyValuePair<uint, IntPtr> t in threads)
            {
                long ip = Peek(process, t.Value, context, null, out length), before;
                if (last.TryGetValue(t.Key, out before) && before != ip) moves[t.Key] = (moves.ContainsKey(t.Key) ? moves[t.Key] : 0) + 1;
                last[t.Key] = ip;
            }
            Thread.Sleep(30);
        }
        List<uint> busy = new List<uint>(moves.Keys);
        busy.Sort(delegate(uint a, uint b) { return moves[b].CompareTo(moves[a]); });
        // The thread of the main window always, even if it seems to wait.
        uint main = 0;
        int largest = 0;
        EnumWindows(delegate(IntPtr w, IntPtr unused)
        {
            uint owner, thread = GetWindowThreadProcessId(w, out owner);
            Rect r;
            if (owner == pid && IsWindowVisible(w) && GetClientRect(w, out r) && r.right * r.bottom > largest) { largest = r.right * r.bottom; main = thread; }
            return true;
        }, IntPtr.Zero);
        if (threads.ContainsKey(main)) { busy.Remove(main); busy.Insert(0, main); if (!moves.ContainsKey(main)) moves[main] = 0; }
        // While SOLIDWORKS starts, another window can be the largest. The thread that starts it began in the program itself.
        foreach (KeyValuePair<uint, IntPtr> t in threads)
        {
            IntPtr began;
            NtQueryInformationThread(t.Value, 9, out began, 8, IntPtr.Zero);
            if (t.Key == main || !(Place(began.ToInt64()) ?? "").StartsWith("sldworks.exe", StringComparison.OrdinalIgnoreCase)) continue;
            busy.Remove(t.Key);
            busy.Insert(0, t.Key);
            if (!moves.ContainsKey(t.Key)) moves[t.Key] = 0;
            break;
        }
        int most = when == "sldworks" ? 2 : 4;
        if (busy.Count > most) busy.RemoveRange(most, busy.Count - most);
        Say("look|" + when + "|" + threads.Count + " threads, " + moves.Count + " not waiting");
        Dictionary<long, string> callers = new Dictionary<long, string>();
        byte[] stack = new byte[24576], code = new byte[8];
        foreach (uint id in busy)
        {
            IntPtr start, read;
            NtQueryInformationThread(threads[id], 9, out start, 8, IntPtr.Zero);
            Dictionary<string, int> chains = new Dictionary<string, int>(), each = new Dictionary<string, int>();
            Stopwatch clock = Stopwatch.StartNew();
            int samples = 0;
            for (; samples < 120 && clock.Elapsed.TotalSeconds < 3; samples++)
            {
                long ip = Peek(process, threads[id], context, stack, out length);
                List<string> chain = new List<string>();
                chain.Add("at " + (Place(ip) ?? "?").Split('+')[0]);
                for (int i = 0; i + 8 <= length; i += 8)
                {
                    long value = BitConverter.ToInt64(stack, i);
                    string name;
                    if (value < 0x10000) continue;
                    if (!callers.TryGetValue(value, out name))
                    {
                        name = Place(value);
                        if (name != null && (!ReadProcessMemory(process, new IntPtr(value - 8), code, new IntPtr(8), out read) || !AfterCall(code))) name = null;
                        callers[value] = name;
                    }
                    if (name != null) chain.Add(name);
                }
                foreach (string name in new HashSet<string>(chain)) each[name] = (each.ContainsKey(name) ? each[name] : 0) + 1;
                string text = string.Join(" < ", chain.GetRange(0, Math.Min(chain.Count, 24)).ToArray());
                chains[text] = (chains.ContainsKey(text) ? chains[text] : 0) + 1;
                Thread.Sleep(5);
            }
            Say("look|" + when + "|thread " + id + (id == main ? " (main window)" : "") + " began in " + (Place(start.ToInt64()) ?? "?") + ", moved " + moves[id] + " of 7, " + samples + " samples");
            Top("look|" + when + "|  in ", each, 70);
            Top("look|" + when + "|  stack ", chains, 14);
        }
        foreach (IntPtr h in threads.Values) CloseHandle(h);
        CloseHandle(process);
        Marshal.FreeHGlobal(memory);
    }

    static bool AfterCall(byte[] c)
    {
        if (c[3] == 0xe8) return true;                                                     // call near
        for (int n = 2; n <= 7; n++) if (c[8 - n] == 0xff && (c[9 - n] & 0x38) == 0x10) return true; // call through a register or memory
        return false;
    }

    static void Top(string prefix, Dictionary<string, int> counts, int most)
    {
        List<KeyValuePair<string, int>> list = new List<KeyValuePair<string, int>>(counts);
        list.Sort(delegate(KeyValuePair<string, int> a, KeyValuePair<string, int> b) { return b.Value.CompareTo(a.Value); });
        for (int i = 0; i < list.Count && i < most; i++) Say(prefix + list[i].Value + " " + list[i].Key);
    }

    // Inspects while the main thread of this program does the step.
    static Thread InspectDuring(string when, uint pid)
    {
        Thread t = new Thread(delegate()
        {
            Thread.Sleep(500);
            try { Inspect(when, pid); } catch (Exception e) { Say("error|" + when + "|" + Clean(e.Message)); }
        });
        t.IsBackground = true;
        t.Start();
        return t;
    }

    // Shorter work for the profiles. The pauses give the Mac time to finish the profile before.
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr window, uint what);

    // The web pages inside SOLIDWORKS: size, whether it shows, and the titles from the page outwards.
    static void Pages()
    {
        EnumWindows(delegate(IntPtr top, IntPtr unused)
        {
            EnumProc page = delegate(IntPtr w, IntPtr u)
            {
                StringBuilder name = new StringBuilder(200);
                GetClassNameW(w, name, name.Capacity);
                if (name.ToString().IndexOf("Chrome_WidgetWin", StringComparison.Ordinal) != 0) return true;
                Rect r;
                GetClientRect(w, out r);
                string line = r.right + "x" + r.bottom + (IsWindowVisible(w) ? " shows" : " hidden");
                for (IntPtr p = w; p != IntPtr.Zero && line.Length < 600; p = GetAncestor(p, 1))
                {
                    StringBuilder title = new StringBuilder(100);
                    GetClassNameW(p, name, name.Capacity);
                    InternalGetWindowText(p, title, title.Capacity);
                    line += " < " + name + " '" + title + "'";
                    if (p == top) break;
                }
                Say("look|page|" + Clean(line));
                return true;
            };
            page(top, IntPtr.Zero);
            EnumChildWindows(top, page, IntPtr.Zero);
            return true;
        }, IntPtr.Zero);
    }

    static void Look(uint cad)
    {
        Step("profile idle, nothing open", delegate { Thread.Sleep(8000); return null; });
        Modules(cad);
        Step("look at idle", delegate { Inspect("idle", cad); return null; });
        object doc = null, s = null;
        Step("new part", delegate
        {
            doc = Call(sw, "NewDocument", Call(sw, "GetUserPreferenceStringValue", 8), 0, 0.0, 0.0);
            Need(doc, "a new part");
            return null;
        });
        if (doc == null) return;
        Thread.Sleep(12000);
        Modules(cad);
        int top = 0, all = 0;
        EnumWindows(delegate(IntPtr w, IntPtr unused)
        {
            uint pid;
            GetWindowThreadProcessId(w, out pid);
            if (pid == cad) { top++; EnumChildWindows(w, delegate(IntPtr c, IntPtr u) { all++; return true; }, IntPtr.Zero); }
            return true;
        }, IntPtr.Zero);
        Say("value|windows|" + top + " with " + all + " inside them");
        Step("profile idle, part open", delegate { Thread.Sleep(8000); return null; });
        Thread.Sleep(12000);
        Step("sketch", delegate
        {
            s = Get(doc, "SketchManager");
            Need(Call(Get(doc, "Extension"), "SelectByID2", "Front Plane", "PLANE", 0.0, 0.0, 0.0, false, 0, nothing, 0), "selecting the Front Plane");
            Call(s, "InsertSketch", true);
            return null;
        });
        Step("profile drawing circles", delegate
        {
            Stopwatch clock = Stopwatch.StartNew();
            List<double> times = new List<double>();
            for (int i = 0; clock.Elapsed.TotalSeconds < 8; i++)
            {
                Stopwatch one = Stopwatch.StartNew();
                Circle(s, 0.03 * (i % 10), 0.03 * (i / 10), 0.008);
                times.Add(one.Elapsed.TotalMilliseconds);
            }
            return Spread(times);
        });
        Thread.Sleep(12000);
        Step("extrude", delegate
        {
            Call(doc, "ClearSelection2", true);
            Call(s, "InsertSketch", true);
            Need(Call(Get(doc, "FeatureManager"), "FeatureExtrusion2", true, false, false, 0, 0, 0.02, 0.0, false,
                false, false, false, 0.0, 0.0, false, false, false, false, true, true, true, 0, 0.0, false), "the extrude");
            Call(doc, "ShowNamedView2", "*Isometric", 7);
            Call(doc, "ViewZoomtofit2");
            return null;
        });
        Step("profile turning", delegate { return Turn(doc, 8); });
        Thread.Sleep(12000);
        Modules(cad);
        Step("look at turning", delegate
        {
            Thread t = InspectDuring("turning", cad);
            string frames = null;
            while (t.IsAlive) frames = Turn(doc, 2);
            return frames;
        });
        Step("close the part", delegate { Close(doc); return null; });
    }

    static object Cut(object doc, Action<object> draw)
    {
        object sketch = Get(doc, "SketchManager");
        Call(doc, "ClearSelection2", true);
        Need(Call(Get(doc, "Extension"), "SelectByID2", "Front Plane", "PLANE", 0.0, 0.0, 0.0, false, 0, nothing, 0), "selecting the Front Plane");
        Call(sketch, "InsertSketch", true);
        draw(sketch);
        Call(doc, "ClearSelection2", true);
        Call(sketch, "InsertSketch", true);
        object cut = Call(Get(doc, "FeatureManager"), "FeatureCut3", true, false, true, 1, 0, 0.02, 0.0,
            false, false, false, false, 0.0, 0.0, false, false, false, false, false, true, true, false, false, false, 0, 0.0, false);
        Need(cut, "the cut");
        return cut;
    }

    static void Circle(object sketch, double x, double y, double r)
    {
        Need(Call(sketch, "CreateCircleByRadius", x, y, 0.0, r), "a circle");
    }

    static void Close(object doc) { if (doc != null) Call(sw, "CloseDoc", Call(doc, "GetTitle")); }

    [STAThread] static int Main(string[] args)
    {
        if (args.Length > 2 && args[1] == "inspect") // to try it on another program
        {
            uint other = (uint)Process.GetProcessesByName(args[2])[0].Id;
            Modules(other);
            Inspect(args[2], other);
            return 0;
        }
        if (args.Length > 1 && args[1] == "ready") // waits until SOLIDWORKS has started, for the Linux test
        {
            for (DateTime end = DateTime.UtcNow.AddMinutes(8); DateTime.UtcNow < end; Thread.Sleep(500))
            {
                try { if ((bool)Get(Marshal.GetActiveObject("SldWorks.Application"), "StartupProcessCompleted")) { Say("ready"); return 0; } }
                catch (Exception) { } // not there yet, or busy
            }
            return 1;
        }
        string folder = args[0], part = Path.Combine(folder, "plate.SLDPRT"), assembly = Path.Combine(folder, "plates.SLDASM");
        Directory.CreateDirectory(folder);
        Thread watch = new Thread(Watch);
        watch.IsBackground = true;
        watch.Start();
        if (!Step("connect", delegate { sw = Marshal.GetActiveObject("SldWorks.Application"); return null; })) return 1;
        if (Get(sw, "ActiveDoc") != null) { Say("error|connect|a document is open"); return 1; }
        try { Say("value|SOLIDWORKS|" + Call(sw, "RevisionNumber")); } catch (Exception e) { Say("error|connect|" + Clean(e.Message)); }

        uint cad = Cad();
        IntPtr main = IntPtr.Zero;
        Rect size = new Rect();
        EnumWindows(delegate(IntPtr w, IntPtr unused)
        {
            uint pid; Rect r;
            GetWindowThreadProcessId(w, out pid);
            if (pid == cad && IsWindowVisible(w) && GetClientRect(w, out r) && r.right * r.bottom > size.right * size.bottom) { main = w; size = r; }
            return true;
        }, IntPtr.Zero);
        Say("value|window|" + size.right + "x" + size.bottom);

        if (args.Length > 1 && args[1] == "start") // SOLIDWORKS has just started; run.py watched it
        {
            Modules(cad);
            Pages();
            Step("ask SOLIDWORKS to quit", delegate { Call(sw, "ExitApp"); return null; });
            Say("value|failed steps|" + failed);
            return 0;
        }

        if (args.Length > 1 && args[1] == "look")
        {
            Look(cad);
            Step("ask SOLIDWORKS to quit", delegate { Call(sw, "ExitApp"); return null; });
            Say("value|failed steps|" + failed);
            return 0;
        }

        Step("idle, nothing open", delegate { Thread.Sleep(8000); return null; });
        Step("window message", delegate
        {
            IntPtr unused;
            return Repeat(200, delegate { SendMessageTimeoutW(main, 0, IntPtr.Zero, IntPtr.Zero, 0, 5000, out unused); Thread.Sleep(2); });
        });
        Step("smallest API call", delegate { return Repeat(200, delegate { Call(sw, "RevisionNumber"); }); });

        object doc = null, plate = null, fine = null, sketch = null;
        bool made = Step("new part", delegate
        {
            doc = Call(sw, "NewDocument", Call(sw, "GetUserPreferenceStringValue", 8), 0, 0.0, 0.0);
            Need(doc, "a new part");
            return null;
        });
        if (!made) return 1;
        made = Step("first extrude", delegate
        {
            sketch = Get(doc, "SketchManager");
            Need(Call(Get(doc, "Extension"), "SelectByID2", "Front Plane", "PLANE", 0.0, 0.0, 0.0, false, 0, nothing, 0), "selecting the Front Plane");
            Call(sketch, "InsertSketch", true);
            Need(Call(sketch, "CreateCornerRectangle", 0.0, 0.0, 0.0, 0.5, 0.2, 0.0), "the rectangle");
            Call(doc, "ClearSelection2", true);
            Call(sketch, "InsertSketch", true);
            plate = Call(Get(doc, "FeatureManager"), "FeatureExtrusion2", true, false, false, 0, 0, 0.02, 0.0, false,
                false, false, false, 0.0, 0.0, false, false, false, false, true, true, true, 0, 0.0, false);
            Need(plate, "the extrude");
            Call(doc, "ShowNamedView2", "*Isometric", 7);
            Call(doc, "ViewZoomtofit2");
            return null;
        });
        if (!made) { Close(doc); return 1; }
        Step("36 holes, drawn one by one", delegate
        {
            string spread = null;
            Cut(doc, delegate(object s) { spread = Repeat(36, delegate(int i) { Circle(s, 0.025 + 0.03 * (i % 6), 0.025 + 0.03 * (i / 6), 0.008); }); });
            return spread;
        });
        Step("196 holes in one go", delegate
        {
            Cut(doc, delegate(object s)
            {
                object fast = s;
                fast.GetType().InvokeMember("AddToDB", BindingFlags.SetProperty, null, fast, new object[] { true });
                try { for (int i = 0; i < 196; i++) Circle(s, 0.215 + 0.013 * (i % 14), 0.015 + 0.013 * (i / 14), 0.004); }
                finally { fast.GetType().InvokeMember("AddToDB", BindingFlags.SetProperty, null, fast, new object[] { false }); }
            });
            return null;
        });
        Step("10 cuts, one after another", delegate
        {
            return Repeat(10, delegate(int i)
            {
                fine = Cut(doc, delegate(object s) { Circle(s, i % 2 == 0 ? 0.42 : 0.46, 0.025 + 0.035 * (i / 2), 0.008); });
            });
        });
        Step("change a size and rebuild", delegate
        {
            object depth = Call(doc, "Parameter", "D1@" + Get(plate, "Name"));
            return Repeat(6, delegate(int i)
            {
                if (Convert.ToInt32(Call(depth, "SetSystemValue3", i % 2 == 0 ? 0.025 : 0.02, 1, null)) != 0) throw new Exception("the size was refused");
                Need(Call(doc, "EditRebuild3"), "the rebuild");
            });
        });
        Step("suppress and restore a cut", delegate
        {
            return Repeat(6, delegate(int i) { Need(Call(fine, "SetSuppression2", i % 2, 1, null), "the change"); });
        });
        Step("rebuild everything", delegate { return Repeat(6, delegate { Need(Call(doc, "ForceRebuild3", false), "the rebuild"); }); });
        Step("mass properties", delegate { return Repeat(6, delegate { Get(Call(Get(doc, "Extension"), "CreateMassProperty"), "Volume"); }); });
        Step("select in the tree", delegate
        {
            object ext = Get(doc, "Extension");
            string name = (string)Get(plate, "Name");
            return Repeat(30, delegate(int i)
            {
                Need(Call(ext, "SelectByID2", i % 2 == 0 ? name : "Front Plane", i % 2 == 0 ? "BODYFEATURE" : "PLANE", 0.0, 0.0, 0.0, false, 0, nothing, 0), "the selection");
            });
        });
        Call(doc, "ClearSelection2", true);
        Step("idle, part open", delegate { Thread.Sleep(6000); return null; });
        Step("turn the part, wireframe", delegate { Call(doc, "ViewDisplayWireframe"); return Turn(doc, 5); });
        Step("turn the part, shaded", delegate { Call(doc, "ViewDisplayShaded"); return Turn(doc, 5); });
        Step("zoom", delegate
        {
            object view = Get(doc, "ActiveView");
            string spread = Repeat(40, delegate(int i) { Call(view, "ZoomByFactor", i % 20 < 10 ? 1.1 : 1 / 1.1); Call(view, "GraphicsRedraw", nothing); });
            return spread;
        });
        // The Mac side looks inside SOLIDWORKS during these two. That slows it down, so they are not results.
        Step("profile turning", delegate { return Turn(doc, 12); });
        Step("profile rebuilding", delegate
        {
            Stopwatch clock = Stopwatch.StartNew();
            int n = 0;
            while (clock.Elapsed.TotalSeconds < 12) { Call(doc, "ForceRebuild3", false); n++; }
            return "n=" + n;
        });

        if (Step("save the part", delegate { Need(Call(doc, "SaveAs", part), "saving"); return null; }))
        {
            Step("close the part", delegate { Close(doc); doc = null; return null; });
            Step("open the part", delegate { doc = Call(sw, "OpenDoc", part, 1); Need(doc, "opening"); return null; });
            object group = null;
            if (Step("new assembly", delegate
            {
                group = Call(sw, "NewDocument", Call(sw, "GetUserPreferenceStringValue", 9), 0, 0.0, 0.0);
                Need(group, "a new assembly");
                return null;
            }))
            {
                Step("add 12 parts", delegate
                {
                    return Repeat(12, delegate(int i) { Need(Call(group, "AddComponent5", part, 0, "", false, "", 0.6 * (i % 3), 0.3 * (i / 3), 0.0), "adding a part"); });
                });
                Step("rebuild the assembly", delegate { return Repeat(4, delegate { Need(Call(group, "ForceRebuild3", false), "the rebuild"); }); });
                Step("turn the assembly", delegate
                {
                    Call(group, "ShowNamedView2", "*Isometric", 7);
                    Call(group, "ViewZoomtofit2");
                    return Turn(group, 5);
                });
                bool saved = Step("save the assembly", delegate { Need(Call(group, "SaveAs", assembly), "saving"); return null; });
                Step("close the assembly", delegate { Close(group); group = null; return null; });
                Step("close the part again", delegate { Close(doc); doc = null; return null; });
                if (saved)
                {
                    Step("open the assembly", delegate { group = Call(sw, "OpenDoc", assembly, 2); Need(group, "opening"); return null; });
                    Step("close the assembly again", delegate { Close(group); return null; });
                }
            }
        }
        // Only the test's own documents were open, and SOLIDWORKS was started for the test.
        if (doc != null) Step("close what is left", delegate { Close(doc); return null; });
        Step("ask SOLIDWORKS to quit", delegate { Call(sw, "ExitApp"); return null; });
        Say("value|failed steps|" + failed);
        return 0;
    }
}
