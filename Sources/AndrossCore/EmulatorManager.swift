import Foundation

public final class EmulatorManager: Sendable {
    public static let shared = EmulatorManager()

    /// Where andross keeps the Android it downloads.
    public static let ownAndroidHome = NSHomeDirectory() + "/Library/Application Support/andross/Android"

    /// Where earlier versions had another tool put it. A Mac that has one
    /// there keeps using it; nothing is downloaded twice.
    static let earlierAndroidHome = "/opt/homebrew/share/android-commandlinetools"

    /// The folder holding `emulator`, `platform-tools` and `system-images`.
    public let androidHome: String

    private init() {
        // Before anything at all is started: some of it is started with
        // this process's own environment and not through Shell.
        _ = Shell.adbLeavesUSBAlone
        // Before anything else here runs adb.
        defer { startAdbHelper() }
        let fm = FileManager.default
        let own = Self.ownAndroidHome, earlier = Self.earlierAndroidHome
        // Only when it can be added to: another version of Android would
        // have to go there.
        androidHome = !fm.fileExists(atPath: own + "/emulator/emulator")
            && fm.fileExists(atPath: earlier + "/emulator/emulator")
            && fm.isWritableFile(atPath: earlier) ? earlier : own
    }

    /// Where phones are kept. Android's own place for them, shared with
    /// Google's tools.
    var phonesFolder: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".android/avd")
    }

    // MARK: - Spawned-process registry
    //
    // An emulator that is still booting has NOT yet registered with adb, so
    // `stopAll()` (which only sees adb-visible serials) cannot kill it — the
    // user presses "stop" and an orphan emulator keeps booting in the
    // background. We therefore keep weak-ish handles to every emulator process
    // we spawn, so a stop can also terminate boots that are still in flight.
    private let liveProcessesLock = NSLock()
    nonisolated(unsafe) private var _liveProcesses: [Process] = []

    /// The spawned emulators whose Android came up, by process id. One of
    /// these that adb no longer lists is shutting down, not starting.
    nonisolated(unsafe) private var _cameUp: Set<Int32> = []
    /// One stop at a time: a second one waits for the first to be done,
    /// and so never ends a phone that is halfway through shutting down.
    private let stopLock = NSLock()

    private func spawnedRunning() -> [Process] {
        liveProcessesLock.lock()
        defer { liveProcessesLock.unlock() }
        _liveProcesses = ProcessRegistry.pruned(_liveProcesses)
        return _liveProcesses
    }

    private func noteCameUp(_ pid: Int32) {
        liveProcessesLock.lock()
        defer { liveProcessesLock.unlock() }
        _cameUp = _cameUp.intersection(_liveProcesses.map(\.processIdentifier)).union([pid])
    }

    private func cameUp(_ process: Process) -> Bool {
        liveProcessesLock.lock()
        defer { liveProcessesLock.unlock() }
        return _cameUp.contains(process.processIdentifier)
    }

    private func registerSpawned(_ process: Process) {
        liveProcessesLock.lock()
        defer { liveProcessesLock.unlock() }
        _liveProcesses = ProcessRegistry.pruned(_liveProcesses)
        _liveProcesses.append(process)
    }

    /// Terminate (SIGTERM) every emulator process we spawned that is still
    /// running, and drop dead handles. Returns the number signalled. This is
    /// the half of shutdown that reaches boots adb can't see yet.
    @discardableResult
    public func terminateSpawnedProcesses() -> Int {
        liveProcessesLock.lock()
        defer { liveProcessesLock.unlock() }
        let signalled = ProcessRegistry.terminateRunning(_liveProcesses)
        _liveProcesses = ProcessRegistry.pruned(_liveProcesses)
        return signalled
    }

    /// Number of spawned emulator processes still running (after pruning dead
    /// handles). Useful for shutdown bookkeeping and status display.
    public var liveSpawnedCount: Int {
        liveProcessesLock.lock()
        defer { liveProcessesLock.unlock() }
        _liveProcesses = ProcessRegistry.pruned(_liveProcesses)
        return _liveProcesses.count
    }

    // MARK: - Tool resolution
    //
    // Always the copies inside the Android folder, never one found on PATH:
    // two different versions of adb restart each other's server.

    public var emulatorPath: String { androidHome + "/emulator/emulator" }

    public var adbPath: String { androidHome + "/platform-tools/adb" }

    public var emulatorInstalled: Bool {
        FileManager.default.fileExists(atPath: emulatorPath)
    }

    // MARK: - adb's helper
    //
    // The first adb command starts a helper that stays for good: it was
    // still there after andross had quit. andross starts it itself, notes
    // which process that is, and stops that one when it quits. A helper it
    // cannot tell for its own is somebody else's, and so is one that
    // somebody else has since come to use. Where there is no answer to a
    // question asked here, the helper is left.

    private let helperLock = NSLock()
    /// Set once andross is on its way out and its phones are off. Under a
    /// lock of its own: the helper's is held across slow commands.
    private let leavingLock = NSLock()
    private nonisolated(unsafe) var leavingNow = false
    private var leaving: Bool {
        get { leavingLock.lock(); defer { leavingLock.unlock() }; return leavingNow }
        set { leavingLock.lock(); leavingNow = newValue; leavingLock.unlock() }
    }
    private static let helperNote = "adbHelperStartedByAndross"

    private static var adbHelperPort: String {
        ProcessInfo.processInfo.environment["ANDROID_ADB_SERVER_PORT"] ?? "5037"
    }

    /// What lsof lists, or nil when it gave no answer. Ending with 1 is its
    /// way of saying it found nothing, which is an answer.
    private static func lsof(_ arguments: [String]) -> [String]? {
        let found = Shell.run(["/usr/sbin/lsof", "-nP"] + arguments, timeout: 3)
        guard found.status == 0 || found.status == 1 else { return nil }
        return found.stdout.split(whereSeparator: \.isNewline).map(String.init)
    }

    private enum Helper { case none, running(Int32), unknown }

    /// The process answering adb commands.
    private static func adbHelper() -> Helper {
        guard let listening = lsof(["-iTCP:\(adbHelperPort)", "-sTCP:LISTEN", "-t"]) else { return .unknown }
        guard let first = listening.first else { return .none }
        return Int32(first).map(Helper.running) ?? .unknown
    }

    /// A process by its number and the moment it started: the number alone
    /// comes round again. Told the same way whatever the Mac's time zone
    /// and language are at the time.
    private static func mark(of pid: Int32) -> String? {
        let started = Shell.run(["TZ=UTC", "LC_ALL=C", "/bin/ps", "-o", "lstart=", "-p", "\(pid)"], timeout: 3)
        let when = started.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return started.ok && !when.isEmpty ? "\(pid) \(when)" : nil
    }

    /// The file a process is running.
    private static func program(of pid: Int32) -> String? {
        lsof(["-a", "-p", "\(pid)", "-d", "txt", "-Fn"])?.first { $0.hasPrefix("n") }.map { String($0.dropFirst()) }
    }

    /// Whether this helper is andross's: the one it noted starting, or one
    /// running the adb andross downloaded for itself, which nothing else
    /// runs. That second way covers one started with no note taken: by an
    /// earlier andross, or by an adb command that found none running.
    private func isOurs(_ pid: Int32) -> Bool {
        if let mark = Self.mark(of: pid), UserDefaults.standard.string(forKey: Self.helperNote) == mark { return true }
        return androidIsOwn && Self.program(of: pid) == adbPath
    }

    /// Start the helper, alone, before anything else runs adb. Several adb
    /// commands started together with no helper each start one, and all but
    /// the first abort: macOS files a crash report for each, one every time
    /// andross opened (seen 2026-12-26). Started alone it took 0.06 s.
    /// The note of it is kept past this run of andross: one that outlives a
    /// crash is still known next time.
    func startAdbHelper() {
        helperLock.lock()
        defer { helperLock.unlock() }
        guard !leaving, FileManager.default.fileExists(atPath: adbPath), case .none = Self.adbHelper(),
              Shell.run([adbPath, "start-server"], timeout: 10).ok,
              case .running(let pid) = Self.adbHelper(), let mark = Self.mark(of: pid) else { return }
        UserDefaults.standard.set(mark, forKey: Self.helperNote)
    }

    /// At quit, once Android is off: stop the helper, if it is andross's
    /// and nobody else is using it. Using it is being connected to it, or
    /// having a device on its list. A phone andross has just turned off
    /// stays listed as offline for a moment after its process has gone
    /// (seen 2026-12-26), and is given that moment; for anything else on
    /// the list there is no waiting.
    public func stopAdbHelperIfOurs() {
        helperLock.lock()
        defer { helperLock.unlock() }
        // Nothing starts one again on the way out: not this, and not an adb
        // command still being repeated for a phone that is now off, which
        // would start a helper of its own a moment after this one is gone.
        leaving = true
        guard FileManager.default.fileExists(atPath: adbPath),
              case .running(let pid) = Self.adbHelper(), isOurs(pid) else { return }
        let own = ProcessInfo.processInfo.processIdentifier
        let deadline = Date().addingTimeInterval(2)
        while true {
            // Both ends of every connection are listed. The helper's own
            // end is not somebody else, and neither is an adb command of
            // andross's that has not ended yet.
            guard let connected = Self.lsof(["-iTCP:\(Self.adbHelperPort)", "-sTCP:ESTABLISHED", "-FpR"]),
                  AndrossParse.lsofProcesses(connected).allSatisfy({ $0.pid == pid || $0.parent == own })
            else { return }
            let listed = Shell.run([adbPath, "devices"], timeout: 5)
            guard listed.ok else { return }
            let devices = AndrossParse.adbListed(listed.stdout)
            if devices.isEmpty { break }
            guard devices.allSatisfy({ $0.serial.hasPrefix("emulator-") && $0.state == "offline" }),
                  Date() < deadline else { return }
            Thread.sleep(forTimeInterval: 0.2)
        }
        Shell.run([adbPath, "kill-server"], timeout: 5)
        UserDefaults.standard.removeObject(forKey: Self.helperNote)
    }

    // MARK: - Device enumeration

    /// Serials of all emulators currently visible to adb (booted enough to register).
    public func connectedEmulators() -> [String] {
        guard !leaving else { return [] }
        let result = Shell.run([adbPath, "devices"])
        guard result.ok else { return [] }
        return AndrossParse.emulatorSerials(from: result.stdout)
    }

    /// Map running emulator serials to the AVD names they were booted from.
    public func runningAVDs() -> [(serial: String, avdName: String)] {
        connectedEmulators().compactMap { serial in
            let result = adb(serial, ["emu", "avd", "name"])
            guard result.ok else { return nil }
            // Output is the AVD name on the first line, then "OK".
            let name = result.stdout
                .components(separatedBy: .newlines)
                .first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return name.isEmpty ? nil : (serial, name)
        }
    }

    /// Block until the device has fully booted (sys.boot_completed == 1).
    @discardableResult
    public func waitForBoot(serial: String, timeoutSeconds: Int = 180,
                            isAlive: () -> Bool = { true }) -> Bool {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        while Date() < deadline, isAlive() {
            let result = adb(serial, ["shell", "getprop", "sys.boot_completed"])
            if result.ok && AndrossParse.bootCompleted(from: result.stdout) {
                return true
            }
            Thread.sleep(forTimeInterval: 2)
        }
        return false
    }

    /// Wait for any emulator to appear and finish booting; returns its serial.
    public func waitForBootedEmulator(timeoutSeconds: Int = 240) -> String? {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        while Date() < deadline {
            if let serial = connectedEmulators().first {
                let remaining = Int(deadline.timeIntervalSinceNow)
                return waitForBoot(serial: serial, timeoutSeconds: max(remaining, 10)) ? serial : nil
            }
            Thread.sleep(forTimeInterval: 2)
        }
        return nil
    }

    /// Run an adb command pinned to a specific device serial.
    @discardableResult
    func adb(_ serial: String, _ args: [String], stdin: String? = nil, timeout: TimeInterval? = nil) -> Shell.Result {
        guard !leaving else { return Shell.Result(status: -1, stdout: "", stderr: "") }
        return Shell.run([adbPath, "-s", serial] + args, stdin: stdin, timeout: timeout)
    }

    // MARK: - AVD lifecycle

    /// The phones on this Mac, by id: each is a `<id>.ini` beside a `<id>.avd`
    /// folder with its settings in it.
    public func listAVDs() -> [String] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: phonesFolder.path) else { return [] }
        return entries.filter { $0.hasSuffix(".ini") }.map { String($0.dropLast(4)) }
            .filter { fm.fileExists(atPath: phonesFolder.appendingPathComponent("\($0).avd/config.ini").path) }
            .sorted()
    }

    /// Give a phone another name to show. Only that line of its settings
    /// changes; the phone's folder, and everything that goes by it, stays.
    /// A running phone can be renamed: it read its settings when it started
    /// and does not write them back (seen 2026-12-25).
    @discardableResult
    public func renamePhone(_ id: String, to name: String) -> Bool {
        let config = phonesFolder.appendingPathComponent("\(id).avd/config.ini")
        guard let text = try? String(contentsOf: config, encoding: .utf8) else { return false }
        let renamed = AndrossParse.phoneSettings(text, renamedTo: name)
        guard renamed != text else { return true }
        return (try? renamed.write(to: config, atomically: true, encoding: .utf8)) != nil
    }

    /// Map each AVD id to the human name to show for it, read from the AVD's
    /// config.ini (`avd.ini.displayname`). Ids with no stored display name map
    /// to themselves, so a caller can always resolve *some* name.
    public func avdDisplayNames(for ids: [String]) -> [String: String] {
        let avdRoot = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".android").appendingPathComponent("avd")
        var map: [String: String] = [:]
        for id in ids {
            map[id] = id
            let config = avdRoot.appendingPathComponent("\(id).avd")
                .appendingPathComponent("config.ini")
            guard let text = try? String(contentsOf: config, encoding: .utf8) else { continue }
            for line in text.components(separatedBy: .newlines) where line.hasPrefix("avd.ini.displayname=") {
                let value = String(line.dropFirst("avd.ini.displayname=".count))
                    .trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { map[id] = value }
                break
            }
        }
        return map
    }

    /// Supported Android device profile configurations (sizes and orientations)
    public enum DeviceProfile: Int, Sendable, CaseIterable {
        case phonePortrait = 1
        case phoneLandscape = 2
        case tabletPortrait = 3
        case tabletLandscape = 4

        public var width: Int {
            switch self {
            case .phonePortrait: return 1080
            case .phoneLandscape: return 2400
            case .tabletPortrait: return 1600
            case .tabletLandscape: return 2560
            }
        }

        public var height: Int {
            switch self {
            case .phonePortrait: return 2400
            case .phoneLandscape: return 1080
            case .tabletPortrait: return 2560
            case .tabletLandscape: return 1600
            }
        }

        public var density: Int {
            switch self {
            case .phonePortrait, .phoneLandscape: return 440
            case .tabletPortrait, .tabletLandscape: return 320
            }
        }

        public var name: String {
            switch self {
            case .phonePortrait: return "Phone (Portrait)"
            case .phoneLandscape: return "Phone (Landscape)"
            case .tabletPortrait: return "Tablet (Portrait)"
            case .tabletLandscape: return "Tablet (Landscape)"
            }
        }
    }

    /// Google's name for the Android andross makes phones on: the one with
    /// the Play Store. A phone on another kind, made by an earlier andross
    /// or by hand, still starts and still gets its Android fetched: past
    /// creation everything goes by the phone's own settings.
    public static let playTag = "google_apis_playstore"

    /// Android API levels offered when creating a device. 34 = Android 14
    /// (current default — broadly compatible); 35 = Android 15.
    public static let supportedAPILevels = [35, 34, 33]
    public static let defaultAPILevel = 34

    /// True when a phone already goes by this id, counting the way the disk
    /// does: "Work" and "work" are one folder, and a phone whose folder was
    /// moved elsewhere still holds its name.
    public func phoneNameTaken(_ id: String) -> Bool {
        let taken = ["\(id).avd", "\(id).ini"].map { $0.lowercased() }
        return ((try? FileManager.default.contentsOfDirectory(atPath: phonesFolder.path)) ?? [])
            .contains { taken.contains($0.lowercased()) }
    }

    /// Make a phone on an Android that is already here (see `download`).
    public func createAVD(
        name: String,
        displayName: String,
        profile: DeviceProfile,
        apiLevel: Int = EmulatorManager.defaultAPILevel,
        storageGiB: Int = EmulatorManager.defaultStorageGiB,
        onProgress: @escaping @Sendable (String, Bool) -> Void
    ) async -> Bool {
        // Never onto a phone that is there: its apps and logins would sit
        // under settings that are not theirs.
        guard !phoneNameTaken(name) else {
            onProgress("A phone with that name is already there.", false)
            return false
        }
        onProgress("Setting up the phone…", false)
        let folder = phonesFolder.appendingPathComponent("\(name).avd")
        let settings = AndrossParse.phoneSettings(displayName: displayName, apiLevel: apiLevel, tag: Self.playTag,
                                                  width: profile.width, height: profile.height, density: profile.density,
                                                  storageGiB: storageGiB)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try settings.write(to: folder.appendingPathComponent("config.ini"), atomically: true, encoding: .utf8)
            try "avd.ini.encoding=UTF-8\npath=\(folder.path)\ntarget=android-\(apiLevel)\n"
                .write(to: phonesFolder.appendingPathComponent("\(name).ini"), atomically: true, encoding: .utf8)
        } catch {
            onProgress("Couldn't create the phone: \(error.localizedDescription)", false)
            return false
        }

        onProgress("The phone is ready.", false)
        return true
    }

    /// Start a virtual device (AVD) in the background (non-blocking).
    ///
    /// Launches the SDK's emulator binary directly (it is not on PATH).
    /// Returns false when the emulator binary is missing or the process
    /// fails to spawn — it does NOT wait for the boot to finish; use
    /// `waitForBootedEmulator()` for that.
    @discardableResult
    public func startAVD(name: String, headless: Bool = false) -> Bool {
        startAVDObserved(name: name, headless: headless) != nil
    }

    /// Start an AVD and hand back a handle that watches how the launch turns
    /// out. Unlike `startAVD`, which only reports whether the process *spawned*,
    /// the returned observation captures the emulator's stderr and its early
    /// exit — so a launch that dies a second later (e.g. "not enough disk
    /// space") can be surfaced instead of vanishing. Returns nil only when the
    /// engine is missing or the process fails to even start.
    public func startAVDObserved(name: String, headless: Bool = false) -> LaunchObservation? {
        guard emulatorInstalled else { return nil }

        // No DNS server is named: the phone asks the ones the Mac uses, and
        // so resolves what the Mac resolves, names of a private network
        // included.
        var args = ["-avd", name, "-gpu", "host", "-memory", "2048"]
        // Fresh, and with no copy of its memory kept on the way down; see
        // "Saved starts".
        args.append(savedStartArgument(forPhone: name))
        if headless {
            // No window and no boot animation, but keep audio: the embedded
            // screen streams the phone's sound over scrcpy, and `-no-audio`
            // would leave the guest with no audio device to capture.
            args += ["-no-window", "-no-boot-anim"]
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: emulatorPath)
        process.arguments = args
        // Android and the phones are where andross keeps them, whatever
        // another Android tool has told this Mac's environment.
        var environment = ProcessInfo.processInfo.environment
        environment["ANDROID_SDK_ROOT"] = androidHome
        environment["ANDROID_HOME"] = androidHome
        environment["ANDROID_AVD_HOME"] = phonesFolder.path
        process.environment = environment

        // Capture stderr (bounded) so a fatal reason is readable; a booted
        // emulator is long-lived and chatty, so the observation caps what it
        // keeps rather than buffering the whole session.
        let errPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe
        let observation = LaunchObservation()
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil   // EOF
            } else {
                observation.appendStderr(data)
            }
        }
        process.terminationHandler = { proc in
            observation.markExited(proc.terminationStatus)
            errPipe.fileHandleForReading.readabilityHandler = nil
        }

        do {
            try process.run()
        } catch {
            return nil
        }
        registerSpawned(process)
        observation.pid = process.processIdentifier

        return observation
    }

    /// Race a freshly-launched emulator to one of three ends: it registers with
    /// adb and finishes booting (`.booted`), its process dies before any device
    /// appears (`.failed`, with the reason distilled from stderr), or neither
    /// happens in time (`.timedOut`). This is the observation `startAVDObserved`
    /// enables — call it off the main thread; it blocks.
    public func awaitLaunchOutcome(_ observation: LaunchObservation,
                                   timeoutSeconds: Int = 240) -> LaunchOutcome {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        while Date() < deadline {
            if let serial = connectedEmulators().first {
                let remaining = max(Int(deadline.timeIntervalSinceNow), 10)
                if waitForBoot(serial: serial, timeoutSeconds: remaining,
                               isAlive: { !observation.hasExited }) {
                    noteCameUp(observation.pid)
                    return .booted(serial)
                }
                return observation.hasExited
                    ? .failed(AndrossParse.emulatorFailureReason(from: observation.stderrText))
                    : .timedOut
            }
            // Died before any device registered — a real launch failure, not a
            // slow boot. The disk-space FATAL lands here (~1s after spawn).
            if observation.hasExited {
                return .failed(AndrossParse.emulatorFailureReason(from: observation.stderrText))
            }
            Thread.sleep(forTimeInterval: 1)
        }
        return .timedOut
    }

    /// Turn every phone off.
    ///
    /// A phone that is up is asked to shut itself down, as holding its power
    /// button would, and given `patience` seconds to do it. Ending the
    /// emulator instead (`emu kill`) is pulling the plug: seen 2026-12-25, a
    /// file written a second before came back empty, where one written
    /// before a shutdown came back whole. The shutdown took 5 s, the plug 3.
    ///
    /// Whatever is left after that is ended: a phone that would not shut
    /// down, and one still starting, which adb cannot see yet and which
    /// would otherwise outlive the stop. Only what was there when the stop
    /// began is touched, so a phone started meanwhile is left alone.
    /// - Returns: Number of adb-visible emulators that were turned off.
    @discardableResult
    public func stopAll(patience: TimeInterval = 20) -> Int {
        stopLock.lock()
        defer { stopLock.unlock() }
        let processes = spawnedRunning()
        let serials = connectedEmulators()
        // Asked with a limit of its own: a phone that is wedged can leave
        // the request hanging, and the stop must still end.
        let asked = serials.filter { adb($0, ["shell", "reboot", "-p"], timeout: 5).ok }
        // adb drops a phone before Android has finished writing its storage
        // out. One that came up and is no longer listed is in that stretch:
        // shut down from inside Android, most likely.
        let leaving = processes.filter { cameUp($0) }
        if !asked.isEmpty || (serials.isEmpty && !leaving.isEmpty) {
            let deadline = Date().addingTimeInterval(patience)
            while Date() < deadline {
                let waited = asked.isEmpty ? leaving : processes
                if !waited.contains(where: \.isRunning),
                   Set(connectedEmulators()).isDisjoint(with: serials),
                   !asked.contains(where: consoleAnswers) { break }
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
        for serial in connectedEmulators() where serials.contains(serial) {
            adb(serial, ["emu", "kill"], timeout: 5)
        }
        ProcessRegistry.terminateRunning(processes)
        removeSpentSavedStarts()
        return serials.count
    }

    /// Whether the emulator behind `emulator-5554` is still there, by the
    /// port its name carries. It tells for a phone this andross did not
    /// start, whose process it has no handle on.
    private func consoleAnswers(_ serial: String) -> Bool {
        guard let port = serial.split(separator: "-").last.flatMap({ Int($0) }) else { return false }
        return Shell.run(["/usr/bin/nc", "-z", "-G", "1", "127.0.0.1", "\(port)"], timeout: 3).ok
    }

    // MARK: - Saved starts
    //
    // The emulator can keep a copy of a phone's memory when it is ended
    // ("default_boot") and start from it next time. Seen 2026-12-25:
    // - It starts in 3 to 5 s where a fresh start takes 12 to 13, and takes
    //   1.6 to 2.5 GB a phone.
    // - What Android had not yet written to its storage when the copy was
    //   made is in the copy only.
    // - Started from a copy older than its storage, a phone is back at the
    //   moment the copy was made: files written since were gone for good.
    // - A copy made as Android shuts down is of a phone that is off; started
    //   from it, the phone never came up.
    // So a phone that shuts down properly cannot keep one. andross makes
    // none. One it finds — left by an earlier andross or by another tool — is
    // started from once, without making another, so that what was only in
    // it reaches the storage; then it is removed, before anything can start
    // from it again.

    private func savedStart(ofPhone name: String) -> URL {
        phonesFolder.appendingPathComponent("\(name).avd/snapshots/default_boot")
    }

    private static let usedMark = "started-from-by-andross"

    /// How to start this phone: fresh, or from the copy it has, one last time.
    func savedStartArgument(forPhone name: String) -> String {
        let fm = FileManager.default
        let saved = savedStart(ofPhone: name)
        let made = (try? fm.attributesOfItem(atPath: saved.appendingPathComponent("snapshot.pb").path))?[.modificationDate] as? Date
        guard let made else { return "-no-snapshot" }
        let mark = saved.appendingPathComponent(Self.usedMark)
        let used = (try? fm.attributesOfItem(atPath: mark.path))?[.modificationDate] as? Date
        // Used already, unless the copy is newer than the mark by more than
        // a start takes: then another tool has made a new one since.
        if let used, made.timeIntervalSince(used) < 120 {
            removeSavedStart(ofPhone: name)
            return "-no-snapshot"
        }
        guard fm.createFile(atPath: mark.path, contents: Data()) else {
            // No way to remember having used it: better not to use it.
            removeSavedStart(ofPhone: name)
            return "-no-snapshot"
        }
        return "-no-snapshot-save"
    }

    /// Remove the copies that have been started from, of phones that are off.
    private func removeSpentSavedStarts() {
        let on = Set(runningAVDs().map(\.avdName))
        for name in listAVDs() where !on.contains(name) {
            let mark = savedStart(ofPhone: name).appendingPathComponent(Self.usedMark)
            if FileManager.default.fileExists(atPath: mark.path) { removeSavedStart(ofPhone: name) }
        }
    }

    /// Remove a phone's saved start.
    /// - Returns: the bytes given back.
    @discardableResult
    public func removeSavedStart(ofPhone name: String) -> Int64 {
        let fm = FileManager.default
        let folder = phonesFolder.appendingPathComponent("\(name).avd/snapshots")
        let saved = folder.appendingPathComponent("default_boot")
        guard fm.fileExists(atPath: saved.path) else { return 0 }
        let size = (fm.enumerator(at: saved, includingPropertiesForKeys: [.fileSizeKey])?
            .compactMap { ($0 as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } }
            .reduce(0, +)).map(Int64.init) ?? 0
        guard (try? fm.removeItem(at: saved)) != nil else { return 0 }
        // The folder holds an index of what was in it; with nothing else
        // saved there it goes too.
        let rest = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0 != ".DS_Store" }
        if rest.allSatisfy({ $0.hasSuffix(".pb") }) { try? fm.removeItem(at: folder) }
        return size
    }

    /// Move a virtual device to the Trash — recoverable, unlike `avdmanager
    /// delete avd`, which erases the `.avd` in place with no way back (it cost
    /// a phone once). The caller shuts the phone down first; a running AVD holds
    /// its files open. Returns false if any piece couldn't be trashed.
    @discardableResult
    public func deleteAVD(name: String) -> Bool {
        let avdHome = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".android")
            .appendingPathComponent("avd")
        let pieces = [avdHome.appendingPathComponent("\(name).avd"),
                      avdHome.appendingPathComponent("\(name).ini")]
        var ok = true
        for url in pieces where FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                ok = false
            }
        }
        return ok
    }

    /// Install a local APK file to the given emulator.
    /// - Parameter userId: restrict the install to one identity; nil installs
    ///   for all identities (data stays isolated per identity either way).
    @discardableResult
    public func installAPK(serial: String, path: String, userId: Int? = nil,
                           onLine: @escaping @Sendable (String, Bool) -> Void) -> Bool {
        onLine("Installing \(URL(fileURLWithPath: path).lastPathComponent)...", false)
        var args = [adbPath, "-s", serial, "install"]
        if let userId { args += ["--user", "\(userId)"] }
        args.append(path)
        return Shell.runStreaming(args, onLine: onLine).ok
    }

    // MARK: - Uninstallation / Purging (Clean Uninstall)

    /// Purge temporary files generated by andross (~/.andross_tmp).
    @discardableResult
    public func purgeTempFiles() -> Bool {
        removeHomeDirectoryItem(".andross_tmp")
    }

    private func removeHomeDirectoryItem(_ name: String) -> Bool {
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Host file sizes

    /// Calculate size of a directory on the macOS host in bytes.
    public func getDirectorySize(path: String) -> Int64 {
        let result = Shell.run(["du", "-sk", path])
        guard result.ok, let bytes = AndrossParse.duBytes(from: result.stdout) else { return 0 }
        return bytes
    }

    /// Get size of a file on the macOS host in bytes.
    public func getFileSize(path: String) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return attrs?[.size] as? Int64 ?? 0
    }

    // MARK: - Free space

    /// Bytes free on the volume that holds the AVDs. Uses statfs-style free size
    /// (not the optimistic "important usage" figure) so it tracks the same
    /// number the emulator's own boot-time disk check sees, and returns
    /// `.max` if the volume can't be probed (never a false "disk full").
    public func availableDiskBytes() -> Int64 {
        let path = URL(fileURLWithPath: NSHomeDirectory()).path
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path),
              let free = attrs[.systemFreeSize] as? Int64 else { return .max }
        return free
    }

    /// The emulator aborts its own boot below roughly this much free space
    /// ("not enough disk space to run avd"). We gate a touch below that so a
    /// boot with real headroom is never blocked, and lean on the launch-failure
    /// surface to catch the narrow margin above it.
    public static let minBootFreeBytes: Int64 = 2 * 1024 * 1024 * 1024

    /// How much a phone may hold, in GiB: chosen when it is made, and fixed
    /// from then on. Seen 2026-12-25: a phone made with 6 still reported
    /// 5.8 G after its settings were changed to 16.
    public static let storageChoicesGiB = [8, 16, 32]
    public static let defaultStorageGiB = 8

    /// Free space a phone needs the first time it starts. The emulator
    /// refuses with less than 1.2 times what the phone may hold, though a
    /// new phone then takes about 1.5 GB of it. Seen 2026-12-25: asked for
    /// 100 GB it said "need 122880.00 MB".
    public static func firstStartFreeBytes(storageBytes: Int64) -> Int64 { storageBytes * 12 / 10 }
    public static func firstStartFreeBytes(storageGiB: Int) -> Int64 { firstStartFreeBytes(storageBytes: Int64(storageGiB) << 30) }

    /// Free space starting this phone takes: a great deal the first time,
    /// little once its storage exists.
    public func freeBytesNeeded(toStart name: String) -> Int64 {
        let folder = phonesFolder.appendingPathComponent("\(name).avd")
        guard !FileManager.default.fileExists(atPath: folder.appendingPathComponent("userdata-qemu.img").path)
        else { return Self.minBootFreeBytes }
        // What the phone's own settings give it; one that does not say gets
        // the emulator's own 6 GiB.
        let storage = (try? String(contentsOf: folder.appendingPathComponent("config.ini"), encoding: .utf8))
            .flatMap(AndrossParse.storageBytes(fromSettings:)) ?? 6 << 30
        return max(Self.minBootFreeBytes, Self.firstStartFreeBytes(storageBytes: storage))
    }

    /// API levels whose Android is already on disk, so creating that phone
    /// won't trigger a multi-GB download. Reads the
    /// `system-images/android-<level>/<tag>/arm64-v8a` layout directly.
    public func installedImageAPILevels() -> Set<Int> {
        let tag = Self.playTag
        let base = URL(fileURLWithPath: androidHome).appendingPathComponent("system-images")
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return [] }
        var levels = Set<Int>()
        for entry in entries where entry.hasPrefix("android-") {
            guard let api = Int(entry.dropFirst("android-".count)) else { continue }
            let imgDir = base.appendingPathComponent(entry)
                .appendingPathComponent(tag).appendingPathComponent("arm64-v8a")
            if let files = try? FileManager.default.contentsOfDirectory(atPath: imgDir.path),
               !files.isEmpty {
                levels.insert(api)
            }
        }
        return levels
    }

    /// Every system image on disk, with its size — what the Storage tile lists
    /// so unused ones can be reclaimed. Newest API first.
    public func installedSystemImages() -> [InstalledImage] {
        let base = URL(fileURLWithPath: androidHome).appendingPathComponent("system-images")
        guard let androidDirs = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return [] }
        var result: [InstalledImage] = []
        for androidDir in androidDirs where androidDir.hasPrefix("android-") {
            guard let api = Int(androidDir.dropFirst("android-".count)) else { continue }
            let apiURL = base.appendingPathComponent(androidDir)
            guard let tags = try? FileManager.default.contentsOfDirectory(atPath: apiURL.path) else { continue }
            for tag in tags {
                let abiURL = apiURL.appendingPathComponent(tag).appendingPathComponent("arm64-v8a")
                guard let files = try? FileManager.default.contentsOfDirectory(atPath: abiURL.path),
                      !files.isEmpty else { continue }
                result.append(InstalledImage(
                    apiLevel: api,
                    tag: tag,
                    sizeBytes: getDirectorySize(path: abiURL.path),
                    sdkPackage: "system-images;android-\(api);\(tag);arm64-v8a",
                    sysdirPrefix: "system-images/android-\(api)/\(tag)/arm64-v8a"))
            }
        }
        return result.sorted { $0.apiLevel > $1.apiLevel }
    }

    /// The `image.sysdir.1` each existing AVD is built on, normalised without a
    /// trailing slash — so the Storage tile can refuse to remove an image a
    /// phone still depends on.
    public func systemImageSysdirsInUse() -> Set<String> {
        let avdRoot = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".android").appendingPathComponent("avd")
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: avdRoot.path) else { return [] }
        var used = Set<String>()
        for entry in entries where entry.hasSuffix(".avd") {
            if let sysdir = systemImageSysdir(ofAVD: String(entry.dropLast(4))) { used.insert(sysdir) }
        }
        return used
    }

    /// The system image one phone is built on, e.g.
    /// `system-images/android-34/google_apis_playstore/arm64-v8a`.
    public func systemImageSysdir(ofAVD name: String) -> String? {
        let config = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".android/avd/\(name).avd/config.ini")
        guard let text = try? String(contentsOf: config, encoding: .utf8),
              let line = text.components(separatedBy: .newlines).first(where: { $0.hasPrefix("image.sysdir.1=") })
        else { return nil }
        let value = line.dropFirst("image.sysdir.1=".count).trimmingCharacters(in: .whitespaces)
        let normalised = value.hasSuffix("/") ? String(value.dropLast()) : value
        return normalised.isEmpty ? nil : normalised
    }

    /// Remove one downloaded version of Android, and the folders above it
    /// that it leaves empty. It can be downloaded again.
    @discardableResult
    public func removeSystemImage(_ image: InstalledImage) -> Bool {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: androidHome).appendingPathComponent("system-images")
        let apiDir = base.appendingPathComponent("android-\(image.apiLevel)")
        let tagDir = apiDir.appendingPathComponent(image.tag)
        do {
            try fm.removeItem(at: tagDir.appendingPathComponent("arm64-v8a"))
        } catch { return false }
        // Only when empty: another kind of Android may share the level.
        for dir in [tagDir, apiDir] {
            if let files = try? fm.contentsOfDirectory(atPath: dir.path), files.isEmpty {
                try? fm.removeItem(at: dir)
            }
        }
        return true
    }
}

/// One Android system image installed on the host — what the Storage tile
/// lists so unused versions can be reclaimed.
public struct InstalledImage: Identifiable, Sendable, Equatable {
    public let apiLevel: Int
    /// SDK tag, e.g. `google_apis_playstore` or `default`.
    public let tag: String
    public let sizeBytes: Int64
    /// The `system-images;android-N;tag;arm64-v8a` id sdkmanager uninstalls by.
    public let sdkPackage: String
    /// The `system-images/android-N/tag/arm64-v8a` path AVDs reference.
    public let sysdirPrefix: String
    public var id: String { sdkPackage }
}

/// How a launched emulator turned out. See `awaitLaunchOutcome`.
public enum LaunchOutcome: Sendable, Equatable {
    /// Booted and reachable at this adb serial.
    case booted(String)
    /// The engine stopped before a device appeared; carries a human reason.
    case failed(String)
    /// Neither booted nor failed within the allotted time.
    case timedOut
}

/// A live handle onto a launching emulator: its (bounded) stderr and whether
/// its process has exited. The emulator process writes from a background
/// thread while the launch-watcher reads from another, so every access is
/// lock-guarded — hence `@unchecked Sendable`.
public final class LaunchObservation: @unchecked Sendable {
    /// The emulator this watches. Set once, before anything else reads it.
    nonisolated(unsafe) var pid: Int32 = 0
    private let lock = NSLock()
    private var _stderr = Data()
    private var _exited = false

    /// Keep only the tail: a fatal reason is emitted early and briefly, while a
    /// booted emulator would otherwise stream megabytes over its lifetime.
    private static let stderrCap = 32 * 1024

    func appendStderr(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        _stderr.append(data)
        if _stderr.count > Self.stderrCap {
            _stderr = _stderr.suffix(Self.stderrCap)
        }
    }

    func markExited(_ status: Int32) {
        lock.lock(); defer { lock.unlock() }
        _exited = true
    }

    public var hasExited: Bool {
        lock.lock(); defer { lock.unlock() }
        return _exited
    }

    public var stderrText: String {
        lock.lock(); defer { lock.unlock() }
        return String(data: _stderr, encoding: .utf8) ?? ""
    }
}

/// Pure bookkeeping for the spawned-emulator-process registry, split out so
/// the keep/terminate logic can be unit-tested with real (non-emulator)
/// processes and without touching the shared singleton's lock.
public enum ProcessRegistry {
    /// Drop handles to processes that are no longer running.
    public static func pruned(_ processes: [Process]) -> [Process] {
        processes.filter { $0.isRunning }
    }

    /// Ask every still-running process to end, and end outright the ones
    /// that have not gone after `grace` seconds. Returns how many were asked.
    @discardableResult
    public static func terminateRunning(_ processes: [Process], grace: TimeInterval = 3) -> Int {
        let running = processes.filter(\.isRunning)
        for process in running { process.terminate() }
        // One that is stuck does not act on being asked, and would be left
        // running with nothing to turn it off: after a moment it is ended
        // outright.
        let deadline = Date().addingTimeInterval(grace)
        while Date() < deadline, running.contains(where: \.isRunning) {
            Thread.sleep(forTimeInterval: 0.1)
        }
        for process in running where process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        return running.count
    }
}

