// SWLauncher for Mac: the window around install.sh, which runs the installer of
// https://github.com/lazy-jubei/solidworks-maker-mac. Lines that start with "@@sw<TAB>" are that
// installer's prompts and progress; every other line is log. Answers go back as single lines.
// Starting the script in its own process group follows that project's InstallerApp.swift (LGPL-2.1-or-later).
import AppKit
import SwiftUI

let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/swlauncher-mac")
let solidworks = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/SolidWorks.app")
let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
let trackpadFile = support.appendingPathComponent("trackpad") // a percentage; the patched Wine reads it for every swipe
let kit = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("SolidWorksMakerMac")
let kitLogs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SolidWorksWine")

// MARK: What each step says

struct Note: Identifiable { let title, body: String; var id: String { title } }

struct Step: Identifiable {
    let id, title, time, text: String
    let notes: [Note]
}

let steps = [
    Step(id: "check", title: "Check this Mac", time: "A few seconds", text: "Looking at macOS, memory, disk space and Firefox.", notes: [
        Note(title: "What you need", body: "macOS 15, 80 GB of free disk space, Firefox, and a SOLIDWORKS for Makers subscription."),
    ]),
    Step(id: "tools", title: "Apple's tools", time: "Only if missing", text: "SOLIDWORKS needs parts from Apple: the Command Line Tools and Rosetta.", notes: [
        Note(title: "A window from macOS", body: "If macOS asks to install the Command Line Tools, click Install. It can hide behind this window. This can take 10 minutes or more."),
    ]),
    Step(id: "download", title: "Get the installer", time: "A few seconds", text: "Downloading one fixed version of the open-source installer, and checking that it is the right file.", notes: []),
    Step(id: "launcher", title: "Get the Launcher", time: "You: sign in", text: "Firefox opens. Sign in to your SOLIDWORKS account and download the 3DEXPERIENCE Launcher.", notes: [
        Note(title: "The right download", body: "The file is called 3DEXPERIENCELauncher.msi. Leave it in Downloads."),
        Note(title: "This is a separate Firefox", body: "It does not know your bookmarks or passwords, and tells the website it is a Windows computer. Otherwise the site hides the download. It is deleted when setup ends."),
    ]),
    Step(id: "wine", title: "Prepare Windows parts", time: "20 to 40 minutes", text: "Setting up Wine, which runs Windows programs on a Mac. You can leave this alone.", notes: [
        Note(title: "Your Mac password", body: "macOS may ask for it once, to install MacPorts (build tools)."),
        Note(title: "It can be quiet for minutes", body: "Look at the line above the log. As long as it says Working, it is not stuck."),
        Note(title: "Keep the Mac plugged in", body: "And leave the lid open. Closing it pauses everything."),
    ]),
    Step(id: "components", title: "Add components", time: "A few minutes", text: "Installing the Launcher and the parts SOLIDWORKS needs for signing in and for 3D.", notes: []),
    Step(id: "start", title: "Click Install", time: "You: one click", text: "In Firefox, click Install next to SOLIDWORKS Design.", notes: [
        Note(title: "Nothing happens?", body: "If Firefox asks for access to apps on your device or network, click Allow. Then wait a minute and click Install again."),
        Note(title: "Install, not Open", body: "Open only works once SOLIDWORKS is installed."),
    ]),
    Step(id: "solidworks", title: "Install SOLIDWORKS", time: "About an hour", text: "Follow the installer from Dassault Systemes. This window continues by itself when it is done.", notes: [
        Note(title: "Do not close it early", body: "The installer window has its own progress bar. Leave it open until it says it is finished."),
        Note(title: "Choose XWB", body: "If it lists editions, pick XWB, 3DEXPERIENCE SOLIDWORKS Professional. That is what a Makers licence covers. Another edition ends in \"License error 20\"."),
        Note(title: "It looks frozen, but it is not", body: "The \"Toolbox Updates\" window can stand still for about 5 minutes."),
    ]),
    Step(id: "finish", title: "Finish", time: "A minute", text: "Making the SolidWorks app and opening it.", notes: []),
]

let launchNotes = [
    Note(title: "Starting takes a minute or more", body: "Click once, then wait. The log below shows what it is doing."),
    Note(title: "Keep the right icon in the Dock", body: "While SOLIDWORKS runs, the Dock shows an icon that cannot start it later. Click Show in Finder and drag that SolidWorks app into the Dock instead."),
    Note(title: "Sign in when asked", body: "Dassault's sign-in window can hide behind others. Press Control-Up to see all windows."),
    Note(title: "It hangs, or does not open again", body: "Click Force Quit SOLIDWORKS. It ends SOLIDWORKS and the parts that can stay behind after you close it. Save first if you still can."),
    Note(title: "License error 20", body: "The wrong edition is installed. It has to be XWB, 3DEXPERIENCE SOLIDWORKS Professional."),
]

func hint(_ text: String) -> String? {
    let t = text.lowercased()
    func has(_ word: String) -> Bool { t.contains(word) }
    if has("license error 20") || has("license not granted") { return "The wrong edition is installed. Install again and choose XWB, SOLIDWORKS Professional." }
    if has("no space left") { return "The disk is full. Free some space, then try again." }
    if has("could not resolve host") || has("curl: (") { return "This looks like a network problem. Check your connection, then try again." }
    if has("macports has no installer") { return "MacPorts does not support this version of macOS yet." }
    if has("user canceled") || has("user cancelled") { return "The password window was closed. Try again, and enter your Mac password." }
    return nil
}

// MARK: The running installer

enum Page: Equatable {
    case overview, working, existing
    case message(title: String, text: String, button: String)
    case waiting(title: String, text: String)
    case url(text: String), msi(text: String)
    case failed(reason: String), finished(text: String)

    var name: String { String("\(self)".prefix { $0 != "(" }) }
}

struct LogLine: Identifiable { let id: Int; let text: String }

final class Model: ObservableObject {
    @Published var page = Page.overview
    @Published var step = -1
    @Published var shown: Int?
    @Published var stage = ""
    @Published var status = ""
    @Published var field = ""
    @Published var log: [LogLine] = []
    @Published var running = false
    @Published var firefox = false
    @Published var hints: [String] = []
    @Published var report: String?
    @Published var installed = FileManager.default.fileExists(atPath: solidworks.path)
    @Published var updating = false
    @Published var forcing = false
    @Published var renewing = false // looking for a new version of this app, or downloading it
    @Published var recording = false
    @Published var collecting = false // the recording has ended and is being sent
    @Published var notice = "" // the result of the last Force Quit or look for updates
    @Published var trackpad = (try? String(contentsOf: trackpadFile, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 25 {
        didSet {
            try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? Data("\(trackpad)\n".utf8).write(to: trackpadFile, options: .atomic)
        }
    }
    var lastNews = Date()

    /// The version whose fixes are built into Wine; the same rules as fixes_version in install.sh.
    var fixesVersion: String {
        func file(_ name: String) -> String? { try? String(contentsOf: kit.appendingPathComponent(name), encoding: .utf8) }
        if let text = (file(".swlauncher-fixes-9") ?? file(".swlauncher-fixes-8") ?? file(".swlauncher-fixes-7") ?? file(".swlauncher-fixes-6") ?? file(".swlauncher-fixes-5") ?? file(".swlauncher-fixes-4") ?? file(".swlauncher-fixes-3") ?? file(".swlauncher-fixes-2"))?.trimmingCharacters(in: .whitespacesAndNewlines) { return text.isEmpty ? "0.5.0" : text }
        return file(".swlauncher-scroll") != nil ? "0.4.0" : "none"
    }

    /// install.sh leaves these files: the first when it made the folder, the second when its fixes are built in.
    var updateReady: Bool {
        installed && FileManager.default.fileExists(atPath: kit.appendingPathComponent(".swlauncher").path)
            && !FileManager.default.fileExists(atPath: kit.appendingPathComponent(".swlauncher-fixes-9").path)
    }

    private let script = Bundle.main.path(forResource: "install", ofType: "sh") ?? ""
    private var group: pid_t = 0
    private var input: Int32 = -1
    private var partial = Data()
    private var count = 0
    private var stopped = "", finishedText = "", failedStage = ""
    private var file: FileHandle?
    private var followed: [URL: UInt64] = [:]
    private var output: FileHandle?

    /// True while the installer works by itself, false while it waits for the user.
    var busy: Bool { if case .working = page { return running }; return false }

    var msiFound: Bool {
        let path = (field as NSString).expandingTildeInPath
        return path.lowercased().hasSuffix(".msi") && FileManager.default.fileExists(atPath: path)
    }

    func start() {
        guard !running else { return }
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = support.appendingPathComponent("install.log")
        if !FileManager.default.fileExists(atPath: path.path) {
            FileManager.default.createFile(atPath: path.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        file = try? FileHandle(forWritingTo: path)
        _ = try? file?.seekToEnd()
        updating = installed
        (step, stage, status, stopped, finishedText, failedStage, hints) = (installed ? -1 : 0, "starting", "", "", "", "", [])
        (page, shown, partial, followed) = (.working, nil, Data(), [:])
        append("##### setup started \(ISO8601DateFormatter().string(from: Date()))")

        var inFDs: [Int32] = [0, 0], outFDs: [Int32] = [0, 0]
        guard pipe(&inFDs) == 0, pipe(&outFDs) == 0 else { page = .failed(reason: "The Mac has no room for another program."); return }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_adddup2(&actions, inFDs[0], 0)
        posix_spawn_file_actions_adddup2(&actions, outFDs[1], 1)
        posix_spawn_file_actions_adddup2(&actions, outFDs[1], 2)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        posix_spawnattr_setpgroup(&attributes, 0) // so that Stop reaches everything it started
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all); sigemptyset(&none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT))
        let words: [String] = ["/bin/bash", script, "engine"]
        let argv: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        var child: pid_t = 0
        let result = posix_spawn(&child, "/bin/bash", &actions, &attributes, argv, envp)
        argv.forEach { free($0) }
        envp.forEach { free($0) }
        posix_spawn_file_actions_destroy(&actions)
        posix_spawnattr_destroy(&attributes)
        close(inFDs[0]); close(outFDs[1])
        guard result == 0 else {
            close(inFDs[1]); close(outFDs[0])
            page = .failed(reason: "The installer did not start: \(String(cString: strerror(result))).")
            return
        }
        (group, input, running) = (child, inFDs[1], true)
        let handle = FileHandle(fileDescriptor: outFDs[0], closeOnDealloc: true)
        handle.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil }
            DispatchQueue.main.async { self?.receive(data) }
        }
        output = handle
        DispatchQueue.global().async { [weak self] in
            var status: Int32 = 0
            while waitpid(child, &status, 0) < 0 && errno == EINTR {}
            let code = status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
            // Let the last output arrive first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.ended(code) }
        }
    }

    private func receive(_ data: Data) {
        partial.append(data)
        while let end = partial.firstIndex(of: 10) {
            let line = String(decoding: partial[partial.startIndex..<end], as: UTF8.self)
            partial.removeSubrange(partial.startIndex...end)
            handle(line)
        }
        if data.isEmpty, !partial.isEmpty { handle(String(decoding: partial, as: UTF8.self)); partial.removeAll() }
    }

    private func handle(_ raw: String) {
        // Progress meters redraw with carriage returns; the last drawing counts.
        let line = raw.split(separator: "\r").last.map(String.init) ?? ""
        lastNews = Date()
        guard line.hasPrefix("@@sw\t") else { append(line); return }
        let f = line.dropFirst(5).split(separator: "\t", omittingEmptySubsequences: false).map { unescape(String($0)) }
        func at(_ i: Int) -> String { i < f.count ? f[i] : "" }
        switch at(0) {
        case "stage":
            if let next = steps.firstIndex(where: { $0.id == at(1) }) { step = next }
            (stage, status, shown) = (at(2), "", nil)
            append("== \(at(2))")
            if case .waiting = page { page = .working }
        case "notify":
            // The vendor's installer makes the shortcut long before it is done, and the kit takes that
            // for the end and says so every few seconds.
            let early = at(1).hasPrefix("SolidWorks is installed. Close")
            let news = early ? "Leave the installer window open until it says it is finished. Only then close it." : at(1)
            if news != status { status = news; append(news) }
        case "wait":
            (page, status, shown) = (.waiting(title: at(1), text: at(2)), at(3), nil)
            if at(4) == "browser" { showFirefox() }
        case "message": (page, shown) = (.message(title: at(2), text: at(3), button: at(1)), nil)
        case "existing": (page, shown) = (.existing, nil)
        case "url": (field, page, shown) = (at(1), .url(text: at(2)), nil)
        case "msi": (field, page, shown) = (at(1), .msi(text: at(2)), nil)
        case "failed": failedStage = at(1)
        case "finished": finishedText = at(1)
        case "mode": break
        default: append(line)
        }
    }

    private func unescape(_ text: String) -> String {
        var result = "", escaped = false
        for c in text {
            if escaped { result.append(c == "n" ? "\n" : c == "t" ? "\t" : c); escaped = false }
            else if c == "\\" { escaped = true }
            else { result.append(c) }
        }
        return result
    }

    private func append(_ text: String) {
        if text.hasPrefix("Stopped: ") { stopped = String(text.dropFirst(9)) }
        if let h = hint(text), !hints.contains(h) { hints.append(h) }
        log.append(LogLine(id: count, text: text))
        count += 1
        if log.count > 3000 { log.removeFirst(1000) }
        try? file?.write(contentsOf: Data((text + "\n").utf8))
    }

    private func ended(_ code: Int32) {
        running = false
        if input >= 0 { close(input); input = -1 }
        installed = FileManager.default.fileExists(atPath: solidworks.path)
        append("##### setup ended with code \(code)")
        try? file?.close()
        file = nil
        shown = nil
        if code == 0 {
            step = steps.count
            objectWillChange.send() // updateReady looks at files
            page = .finished(text: finishedText.isEmpty ? "SOLIDWORKS is installed." : finishedText)
        } else if code == 130 || code == 143 {
            (page, step) = (.overview, -1)
        } else {
            page = .failed(reason: stopped.isEmpty ? "It stopped while \(failedStage.isEmpty ? stage : failedStage). The log below has the details." : stopped)
        }
    }

    func reply(_ answer: String, keepPage: Bool = false) {
        guard input >= 0 else { return }
        if !keepPage { page = .working }
        lastNews = Date()
        let bytes = Array((answer + "\n").utf8)
        _ = write(input, bytes, bytes.count)
    }

    func stop(then done: @escaping () -> Void = {}) {
        guard running else { done(); return }
        let target = group
        kill(-target, SIGTERM)
        DispatchQueue.global().async {
            for _ in 0..<60 where kill(-target, 0) == 0 { usleep(100_000) }
            kill(-target, SIGKILL)
            DispatchQueue.main.async(execute: done)
        }
    }

    // MARK: Firefox

    /// The Firefox of the installer, not the user's own: only that one uses the temporary profile.
    private func setupFirefox() -> NSRunningApplication? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-f", "firefox --no-remote --new-instance --profile /private/tmp/dashboard-profile"]
        p.standardOutput = out
        guard (try? p.run()) != nil else { return nil }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return text.split(separator: "\n").compactMap { pid_t($0) }.lazy.compactMap { NSRunningApplication(processIdentifier: $0) }.first
    }

    func showFirefox() { setupFirefox()?.activate() }

    var needsFirefox: Bool {
        if case .msi = page { return true }
        if case .waiting = page { return steps.indices.contains(step) && steps[step].id == "start" }
        return false
    }

    func tick() {
        if needsFirefox { let now = setupFirefox() != nil; if now != firefox { firefox = now } }
        if case .msi = page { objectWillChange.send() } // a finished download enables Continue
        for (url, from) in followed {
            guard let h = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? h.close() }
            let size = (try? h.seekToEnd()) ?? 0
            guard size != from else { continue }
            try? h.seek(toOffset: size < from ? 0 : from) // the file starts again on each launch
            let data = (try? h.read(upToCount: 64_000)) ?? Data()
            followed[url] = (size < from ? 0 : from) + UInt64(data.count)
            lastNews = Date()
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") { append(String(line)) }
        }
    }

    // MARK: SOLIDWORKS and reports

    func openSolidworks() {
        for name in ["main-launcher.log", "main-runtime/solidworks-run.log"] {
            let url = kitLogs.appendingPathComponent(name)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
            followed[url] = size
        }
        notice = ""
        append("Opening SOLIDWORKS")
        NSWorkspace.shared.openApplication(at: solidworks, configuration: .init()) { [weak self] _, error in
            if let error { DispatchQueue.main.async { self?.append("It did not open: \(error.localizedDescription)") } }
        }
    }

    /// Ends a SOLIDWORKS that hangs, and the parts that stay behind and keep it from opening again.
    func forceQuit() {
        guard !forcing, !running, !renewing else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Force SOLIDWORKS to quit?"
        alert.informativeText = "Changes you have not saved are lost. If SOLIDWORKS is still open, it may also say for up to 20 minutes that there is no licence, because it cannot hand it back."
        let quit = alert.addButton(withTitle: "Force Quit")
        quit.hasDestructiveAction = true
        quit.keyEquivalent = "" // Return must not do this by accident
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script, "force-quit"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = out
        (forcing, notice) = (true, "")
        do { try p.run() } catch {
            (forcing, notice) = (false, "It did not work: \(error.localizedDescription)")
            return
        }
        DispatchQueue.global().async { [weak self] in
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let lines = text.split(separator: "\n").map(String.init)
            DispatchQueue.main.async {
                lines.forEach { self?.append($0) }
                self?.notice = lines.last ?? ""
                self?.forcing = false
            }
        }
    }

    /// Looks on GitHub for a newer version of this app.
    func checkForUpdates() {
        guard !renewing, !running, !forcing else { return }
        (renewing, notice) = (true, "Looking for updates…")
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script, "latest"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { (renewing, notice) = (false, "It did not work: \(error.localizedDescription)"); return }
        DispatchQueue.global().async { [weak self] in
            let newest = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async { self?.found(newest) }
        }
    }

    private func found(_ newest: String) {
        (renewing, notice) = (false, "")
        if newest.isEmpty { notice = "GitHub could not be reached. Check your internet connection, then try again."; return }
        guard newest.compare(version, options: .numeric) == .orderedDescending else {
            notice = updateReady ? "SWLauncher \(version) is the newest version. Click Update above to add its fixes to SOLIDWORKS."
                : "You have the newest version, \(version)."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Version \(newest) is available"
        alert.informativeText = "You have \(version). SWLauncher downloads the new version, closes, and opens again. If there are new fixes for SOLIDWORKS too, it then adds them, which takes a few minutes. Save your work and quit SOLIDWORKS first."
        alert.addButton(withTitle: "Update")
        alert.addButton(withTitle: "Not now")
        if alert.runModal() == .alertFirstButtonReturn { replaceApp() }
    }

    /// install.sh downloads and checks the new app, says READY, waits until this one has quit, and opens the new one.
    func replaceApp() {
        guard !renewing, !running, !forcing else { return }
        (renewing, notice) = (true, "Downloading the new version…")
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script, "replace-app", String(ProcessInfo.processInfo.processIdentifier)]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = out
        do { try p.run() } catch { (renewing, notice) = (false, "It did not work: \(error.localizedDescription)"); return }
        DispatchQueue.global().async { [weak self] in
            var lines: [String] = []
            var data = Data()
            while !lines.contains("READY") {
                let more = out.fileHandleForReading.availableData
                if more.isEmpty { break }
                data.append(more)
                lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
            }
            let ready = lines.contains("READY"), last = lines.last ?? "The update did not start."
            DispatchQueue.main.async {
                if ready { NSApp.terminate(nil); return }
                self?.renewing = false
                self?.notice = last
            }
        }
    }

    /// The new app was opened by the old one's update: go on with the fixes for Wine.
    func continueUpdate() {
        if updateReady { start() } else { notice = "Updated to version \(version)." }
    }

    /// problem/record.py opens SOLIDWORKS and records until finishRecording; its last line is the result.
    func recordProblem() {
        guard !recording else { return }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script, "record"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = out
        (recording, collecting, notice) = (true, false, "")
        do { try p.run() } catch { (recording, notice) = (false, "It did not work: \(error.localizedDescription)"); return }
        DispatchQueue.global().async { [weak self] in
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let last = text.split(separator: "\n").last.map(String.init) ?? ""
            DispatchQueue.main.async {
                self?.recording = false
                self?.notice = last
            }
        }
    }

    func finishRecording(_ word: String) {
        try? Data("\(word)\n".utf8).write(to: support.appendingPathComponent("recording"), options: .atomic)
        collecting = true
    }

    func makeReport() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script, "report"]
        p.environment = ProcessInfo.processInfo.environment.merging(["SWL_NO_OPEN": "1"]) { $1 }
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            let text = try? String(contentsOf: support.appendingPathComponent("report.txt"), encoding: .utf8)
            DispatchQueue.main.async { self?.report = text ?? "The report could not be made." }
        }
        try? p.run()
    }

    var reportPlace: String {
        let saved = try? String(contentsOf: support.appendingPathComponent("reports"), encoding: .utf8)
        return saved?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "andrewhughes86/swlauncher"
    }
}

// MARK: Window

struct ContentView: View {
    @ObservedObject var model: Model
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 240).frame(maxHeight: .infinity, alignment: .top).background(Color(nsColor: .windowBackgroundColor))
            Divider()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) { content }
                        .frame(maxWidth: 680, alignment: .leading).padding(28).frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                LogPane(model: model).frame(height: 210)
            }
        }
        .frame(minWidth: 900, minHeight: 640)
        .onReceive(clock) { _ in model.tick() }
        .sheet(isPresented: Binding(get: { model.report != nil }, set: { if !$0 { model.report = nil } })) { ReportSheet(model: model) }
    }

    // The steps

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            entry("Overview", "", selected: model.shown == nil && model.step < 0) { Image(systemName: "house") } action: { model.shown = -1 }
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                entry(s.title, s.time, selected: (model.shown ?? model.step) == i) { icon(i) } action: { model.shown = i == model.step ? nil : i }
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 1) {
                Text("SWLauncher \(version)")
                if model.installed { Text("Fixes for Wine: \(model.fixesVersion)") }
            }
            .font(.caption).foregroundStyle(.secondary).padding(16).textSelection(.enabled)
        }
    }

    private func entry(_ title: String, _ time: String, selected: Bool, @ViewBuilder icon: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon().frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(selected ? .semibold : .regular)
                    if !time.isEmpty { Text(time).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
            .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func icon(_ i: Int) -> some View {
        if i < model.step || (model.step < 0 && model.installed) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else if i > model.step {
            Image(systemName: "circle").foregroundStyle(.tertiary)
        } else if case .failed = model.page {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        } else if model.busy {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: "hand.point.right.fill").foregroundStyle(.orange)
        }
    }

    // The page

    @ViewBuilder private var content: some View {
        if let i = model.shown, i >= 0 {
            heading(steps[i].title)
            text(steps[i].text)
            notes(steps[i].notes)
            if model.running { Button("Back to the current step") { model.shown = nil } }
        } else if model.shown == -1 && model.running {
            overview
        } else {
            current
            if !model.hints.isEmpty {
                ForEach(model.hints, id: \.self) { h in card("Possible cause", h, "lightbulb", .orange) }
            }
            if steps.indices.contains(model.step) { notes(steps[model.step].notes) }
        }
    }

    @ViewBuilder private var overview: some View {
        heading(model.installed ? "SOLIDWORKS is installed" : "Install SOLIDWORKS for Makers")
        if model.installed {
            if model.updateReady && !model.running {
                card("There is an update for Wine: \(model.fixesVersion) \u{2192} \(version)", "Keyboard shortcuts should work right after SOLIDWORKS opens: a hidden page took the keyboard. The buttons for sketch relations, such as Horizontal and Parallel, work too. The update also has the earlier fixes, if you do not have them yet. Save your work and quit SOLIDWORKS first. It takes a few minutes, and your files and settings stay as they are.", "arrow.down.circle.fill", .green)
                Button("Update") { model.start() }
            }
            tiles
            if !model.updateReady { trackpad }
            notes(launchNotes)
        } else {
            text("This sets up SOLIDWORKS on your Mac, step by step. You sign in twice in Firefox; most of the rest is waiting.")
            if model.running { Button("Back to the current step") { model.shown = nil } } else { primary("Start") { model.start() } }
            notes([
                Note(title: "Tested on one Mac so far", body: "SOLIDWORKS 2027 was installed this way on a MacBook Pro M3 with macOS 15.7. If it stops on yours, make a report so that it can be fixed."),
                Note(title: "What it changes", body: "It makes a folder SolidWorksMakerMac in your home folder and an app in your Applications folder. If they are missing, it also installs Apple's Command Line Tools, Rosetta and MacPorts."),
                Note(title: "Time and space", body: "About two hours, and at least 80 GB of free disk space. If you stop, the next try reuses what is already prepared."),
            ])
        }
    }

    private var trackpad: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Trackpad zoom", selection: $model.trackpad) {
                Text("Slowest").tag(6)
                Text("Slow").tag(12)
                Text("Normal").tag(25)
                Text("Fast").tag(50)
                Text("Unchanged").tag(0)
            }
            .pickerStyle(.segmented).frame(maxWidth: 520)
            text("For scrolling and zooming in SOLIDWORKS with a trackpad or Magic Mouse. It works at once, also while SOLIDWORKS is open. Unchanged is how it was before.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var current: some View {
        switch model.page {
        case .overview: overview
        case .working:
            if steps.indices.contains(model.step) {
                heading(steps[model.step].title)
                text(steps[model.step].text)
            } else if model.updating {
                heading("Updating")
                text("This takes a few minutes. Leave SOLIDWORKS closed until it is done.")
            }
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text(sentence(model.stage) + "…").font(.headline) }
            if !model.status.isEmpty { text(model.status).foregroundStyle(.secondary) }
            stopButton
        case let .waiting(title, body):
            heading(title)
            text(body)
            if !model.status.isEmpty { text(model.status).foregroundStyle(.secondary) }
            HStack { if model.needsFirefox { firefoxButton }; stopButton }
        case let .message(title, body, button):
            heading(title.isEmpty ? "Before you continue" : title)
            text(body)
            HStack { primary(button.isEmpty ? "Continue" : button) { model.reply("ok") }; stopButton }
        case .existing:
            heading("SOLIDWORKS is partly set up")
            text("SOLIDWORKS itself is installed, but the last steps were not finished.")
            HStack { primary("Finish setup") { model.reply("update-wine") }; Button("Delete and install again") { model.reply("reinstall") }; stopButton }
        case let .url(body):
            heading("Sign in with Firefox")
            text(body)
            HStack { primary("Open Firefox") { model.reply(model.field.trimmingCharacters(in: .whitespaces)) }; stopButton }
            DisclosureGroup("Use another address") { TextField("https://", text: $model.field).textFieldStyle(.roundedBorder).padding(.top, 6) }
        case let .msi(body):
            heading("Download the Launcher")
            text(body)
            HStack { TextField("3DEXPERIENCELauncher.msi", text: $model.field).textFieldStyle(.roundedBorder); Button("Choose…", action: choose) }
            if model.msiFound {
                Label("Found it", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Waiting for the download").foregroundStyle(.secondary) }
            }
            HStack { primary("Continue") { model.reply((model.field as NSString).expandingTildeInPath) }.disabled(!model.msiFound); firefoxButton; stopButton }
        case let .failed(reason):
            Label(model.updating ? "Update stopped" : "Setup stopped", systemImage: "exclamationmark.triangle.fill").font(.title.bold()).foregroundStyle(.red)
            text(reason)
            HStack { primary("Try again") { model.start() }; reportButton }
        case let .finished(body):
            Label(model.updating ? "Update is done" : "Setup is done", systemImage: "checkmark.seal.fill").font(.title.bold()).foregroundStyle(.green)
            text(body)
            tiles
            trackpad
            notes(launchNotes)
        }
    }

    private var tiles: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Button { model.openSolidworks() } label: { Label("Open\nSOLIDWORKS", systemImage: "play.fill") }
                    .buttonStyle(Tile(color: .accentColor)).keyboardShortcut(.defaultAction)
                Button { model.forceQuit() } label: { Label(model.forcing ? "Closing\nSOLIDWORKS" : "Force Quit\nSOLIDWORKS", systemImage: "xmark.octagon.fill") }
                    .buttonStyle(Tile(color: .red))
                VStack(alignment: .leading, spacing: 8) { finderButton; reportButton; recordButton; updatesButton }
            }
            .disabled(model.forcing || model.running || model.renewing || model.recording)
            if model.recording { recordingCard }
            if !model.notice.isEmpty { text(model.notice).foregroundStyle(.secondary) }
        }
    }

    private var finderButton: some View { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([solidworks]) } }
    private var stopButton: some View { Button("Stop") { model.stop() } }
    private var recordingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.collecting ? "Collecting and sending. This takes about a minute…" : "Recording. SOLIDWORKS opens by itself.").font(.headline)
            if !model.collecting {
                text("Do what goes wrong, in as few steps as you can. Then leave SOLIDWORKS open, come back to this window and click It went wrong.\n\nThat puts the recording on a secret page (a gist) of your own GitHub account, if the GitHub command line tool gh is signed in on this Mac. Anyone who has the link can read it. Without gh, the files only go to a folder. The recording holds clicks, keyboard shortcuts but not what you type, window titles, which can include file names, and error logs. Names, emails and sign-in details are left out where they are recognised.")
                HStack {
                    Button("It went wrong") { model.finishRecording("wrong") }.buttonStyle(.borderedProminent).tint(.orange).controlSize(.large)
                    Button("Cancel") { model.finishRecording("cancel") }.controlSize(.large)
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.orange, lineWidth: 2))
    }

    private var recordButton: some View { Button("Record a problem") { model.recordProblem() }.disabled(model.recording) }
    private var updatesButton: some View { Button("Check for updates") { model.checkForUpdates() } }
    private var reportButton: some View { Button("Make a report…") { model.makeReport() } }

    @ViewBuilder private var firefoxButton: some View {
        if model.firefox { Button("Show Firefox") { model.showFirefox() } }
        else { Button("Open Firefox again") { model.reply("@@relaunch", keepPage: true) } }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.message = "Choose 3DEXPERIENCELauncher.msi"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if panel.runModal() == .OK, let url = panel.url { model.field = url.path }
    }

    private func heading(_ s: String) -> some View { Text(s).font(.title.bold()) }
    private func text(_ s: String) -> some View { Text(s).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
    private func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
    private func primary(_ s: String, action: @escaping () -> Void) -> some View {
        Button(s, action: action).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
    }
    private func notes(_ list: [Note]) -> some View { ForEach(list) { card($0.title, $0.body, "info.circle", .accentColor) } }
    private func card(_ title: String, _ body: String, _ symbol: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 3) { Text(title).fontWeight(.semibold); text(body).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
        .padding(12).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(nsColor: .separatorColor)))
    }
}

/// A large, almost square button: the symbol above two lines of text.
struct Tile: ButtonStyle {
    let color: Color

    func makeBody(configuration: ButtonStyleConfiguration) -> some View { Face(configuration: configuration, color: color) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let color: Color
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label.labelStyle(Stacked())
                .foregroundStyle(.white)
                .frame(width: 124, height: 108)
                .background(color, in: RoundedRectangle(cornerRadius: 14))
                .brightness(configuration.isPressed ? -0.12 : 0)
                .opacity(enabled ? 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private struct Stacked: LabelStyle {
        func makeBody(configuration: LabelStyleConfiguration) -> some View {
            VStack(spacing: 9) {
                configuration.icon.font(.system(size: 28))
                configuration.title.font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.center)
            }
        }
    }
}

struct LogPane: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 1)) { time in
                let (words, color) = activity(time.date)
                HStack(spacing: 8) {
                    Circle().fill(color).frame(width: 9, height: 9)
                    Text(words).font(.callout)
                    Spacer()
                    Button("Show log file") { NSWorkspace.shared.activateFileViewerSelecting([support.appendingPathComponent("install.log")]) }
                        .buttonStyle(.link).font(.callout)
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(model.log) { line in
                            Text(line.text.isEmpty ? " " : line.text).font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(line.text.hasPrefix("==") ? Color.cyan : Color(white: 0.88))
                                .frame(maxWidth: .infinity, alignment: .leading).id(line.id)
                        }
                    }
                    .padding(10).textSelection(.enabled)
                }
                .background(Color(white: 0.11))
                .defaultScrollAnchor(.bottom)
                // After the new line is in the view; before that there is nothing to scroll to.
                .onChange(of: model.log.last?.id) { _, last in
                    DispatchQueue.main.async { if let last { proxy.scrollTo(last, anchor: .bottom) } }
                }
            }
        }
    }

    private func activity(_ now: Date) -> (String, Color) {
        if case .failed = model.page { return ("Stopped with an error", .red) }
        guard model.running else { return (model.installed ? "Installed" : "Not running", .gray) }
        if case .waiting = model.page, steps.indices.contains(model.step), steps[model.step].id == "solidworks" {
            return ("The SOLIDWORKS installer is open. Let it finish", .green)
        }
        guard model.busy else { return ("Waiting for you", .orange) }
        let quiet = Int(now.timeIntervalSince(model.lastNews))
        if quiet < 10 { return ("Working", .green) }
        if quiet < 120 { return ("Working, last news \(quiet) seconds ago", .green) }
        return ("Working, quiet for \(quiet / 60) minutes. Long steps can be quiet for 10 minutes or more", .yellow)
    }
}

struct ReportSheet: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Report").font(.title2.bold())
            Text("Names, emails and sign-in details it recognised were taken out. Read it before you send it."
                 + (model.reportPlace == "andrewhughes86/swlauncher" ? " The GitHub page is public: everyone can read what you post." : ""))
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(model.report ?? "").font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            Text("On the page, click in the big text box, press Command-V, then click Create.").foregroundStyle(.secondary)
            HStack {
                Button("Close") { model.report = nil }
                Spacer()
                Button("Copy only", action: copy)
                Button("Copy and open GitHub") {
                    copy()
                    if let url = URL(string: "https://github.com/\(model.reportPlace)/issues/new?title=Mac%20report") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20).frame(width: 720, height: 520)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(model.report ?? "", forType: .string)
    }
}

// MARK: App

final class Delegate: NSObject, NSApplicationDelegate {
    let model = Model()
    private var shots: Snapshots?

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        if takeNewName() { return }
        NSApp.activate()
        if CommandLine.arguments.contains("--updated") { model.continueUpdate() }
        if ProcessInfo.processInfo.environment["SWL_REPLACE"] != nil { model.replaceApp() } // for the test on GitHub
        if let folder = ProcessInfo.processInfo.environment["SWL_SNAPSHOTS"] { shots = Snapshots(model, URL(fileURLWithPath: folder)) }
    }

    /// Versions up to 0.6.2 put this app in place under its old name when they update. Move it and open it again.
    private func takeNewName() -> Bool {
        let here = Bundle.main.bundleURL.standardizedFileURL, files = FileManager.default
        let folder = files.homeDirectoryForCurrentUser.appendingPathComponent("Applications").standardizedFileURL
        let environment = ProcessInfo.processInfo.environment
        guard here.lastPathComponent == "SOLIDWORKS Setup.app", here.deletingLastPathComponent().path == folder.path,
              environment["SWL_SNAPSHOTS"] == nil, environment["SWL_REPLACE"] == nil else { return false }
        let there = folder.appendingPathComponent("SWLauncher.app")
        if files.fileExists(atPath: there.path) {
            guard Bundle(url: there)?.bundleIdentifier == Bundle.main.bundleIdentifier,
                  (try? files.trashItem(at: there, resultingItemURL: nil)) != nil else { return false }
        }
        guard (try? files.moveItem(at: here, to: there)) != nil else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "n=0; while kill -0 \"$1\" 2> /dev/null && [ $n -lt 50 ]; do n=$((n + 1)); sleep 0.2; done; shift; for i in 1 2 3 4 5; do /usr/bin/open \"$@\" && exit; sleep 1; done",
                       "open", String(ProcessInfo.processInfo.processIdentifier), there.path] + (CommandLine.arguments.contains("--updated") ? ["--args", "--updated"] : [])
        guard (try? p.run()) != nil else {
            try? files.moveItem(at: there, to: here)
            return false
        }
        NSApp.terminate(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.running else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Stop setup?"
        alert.informativeText = "Setup is still running. You can start it again later; it reuses what is already prepared."
        alert.addButton(withTitle: "Keep running")
        alert.addButton(withTitle: "Stop and quit")
        if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        model.stop { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

/// For the test on GitHub: clicks through every page and saves a picture of each.
final class Snapshots {
    private let model: Model, folder: URL
    private var last = "", number = 0, timer: Timer?

    init(_ model: Model, _ folder: URL) {
        (self.model, self.folder) = (model, folder)
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.next() }
    }

    private func next() {
        let now = model.report != nil ? "report" : "\(model.page.name)-\(model.step)"
        if now != last { last = now; picture(now); return }
        if model.report != nil { print("SNAPSHOTS DONE"); fflush(stdout); exit(0) }
        switch model.page {
        case .overview: model.start()
        case .message: model.reply("ok")
        case .existing: model.reply("update-wine")
        case .url: model.reply(model.field)
        case .msi: if model.msiFound { model.reply(model.field) }
        case .failed, .finished: model.makeReport()
        case .working, .waiting: break
        }
    }

    private func picture(_ name: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else { return }
        let view = (window.attachedSheet ?? window).contentView!
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        number += 1
        try? image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(String(format: "%02d-%@.png", number, name)))
        print("page \(name)"); fflush(stdout)
    }
}

@main
struct SetupApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate

    var body: some Scene {
        Window("SWLauncher", id: "setup") { ContentView(model: delegate.model) }
            .defaultSize(width: 1040, height: 760)
            .commands { CommandGroup(replacing: .newItem) {} }
    }
}
