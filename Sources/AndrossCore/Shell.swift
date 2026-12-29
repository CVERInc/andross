import Foundation

/// Minimal process runner.
public enum Shell {
    /// Everything andross runs is either part of macOS or named by its full
    /// path, so children get the system's own PATH and nothing found on the
    /// person's.
    private static let resolvedPath = "/usr/bin:/bin:/usr/sbin:/sbin"

    /// Tells adb's helper to leave USB alone, by the switch adb has for it,
    /// for every program andross starts from here on, however it is started.
    ///
    /// The helper looks over the Mac's USB devices as it starts, for phones.
    /// A disk or a card reader on USB is one of them, and macOS then asks, in
    /// andross's name since andross started the helper, whether "andross"
    /// may "access files on a removable volume". andross uses no phone on
    /// USB and nothing on such a volume. Measured with a helper started alone
    /// from an app of its own, one card reader with a volume in it on the bus:
    /// the question's log entry at 3 starts of 3 as adb ships, at 2 of 2 with
    /// `ADB_LIBUSB=0`, at none of 4 with `ADB_USB=0`.
    ///
    /// The switch is read by the helper only, and only when it starts: any adb
    /// command starts one if none is running, so it is set for all of them.
    /// A helper that is already running is left as it is, whoever started it
    /// (an earlier andross that crashed, too), and so is a value already set.
    /// The cost: a helper andross started does not see a phone on USB. Stopping
    /// it while andross is open does not help: andross runs adb every few
    /// seconds and starts another. The way round is in the README: quit
    /// andross, stop whatever helper is left, start one of one's own, open
    /// andross.
    public static let adbLeavesUSBAlone: Void = { setenv("ADB_USB", "0", 0) }()

    private static func childEnvironment() -> [String: String] {
        _ = adbLeavesUSBAlone
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = resolvedPath
        // Said again here: the line above changes this process's environment,
        // and what Foundation hands back may be an earlier reading of it.
        if env["ADB_USB"] == nil { env["ADB_USB"] = "0" }
        return env
    }

    /// Quote a value for a *remote* shell. `adb shell a b c` joins its arguments
    /// with spaces and hands the line to the phone's sh, so anything a person
    /// typed has to be quoted here or it is split — or run.
    public static func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public struct Result: Sendable {
        public let status: Int32
        public let stdout: String
        public let stderr: String
        public var ok: Bool { status == 0 }
    }

    /// Run a command and capture stdout as raw bytes (for binary payloads
    /// like PNG frames, where String decoding would corrupt the data).
    public static func runData(_ args: [String]) -> (status: Int32, stdout: Data) {
        guard let first = args.first else { return (-1, Data()) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = args
        process.environment = childEnvironment()

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        // group.wait() below establishes happens-before with these async
        // writes, so the mutation is safe despite crossing an isolation
        // boundary — nonisolated(unsafe) documents that instead of hiding it.
        nonisolated(unsafe) var data = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        // Nobody reads stderr here, but the pipe still has to be drained —
        // otherwise a chatty child blocks on write() once the kernel pipe
        // buffer fills, hanging this call indefinitely.
        group.enter()
        DispatchQueue.global().async {
            _ = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        do {
            try process.run()
        } catch {
            _ = first
            return (-1, Data())
        }
        process.waitUntilExit()
        group.wait()
        return (process.terminationStatus, data)
    }

    /// Run a command and capture its output.
    @discardableResult
    ///
    /// With `timeout`, a command still running after that many seconds is
    /// ended, and its status says it did not succeed.
    public static func run(_ args: [String], cwd: URL? = nil, stdin: String? = nil,
                           timeout: TimeInterval? = nil) -> Result {
        guard let first = args.first else {
            return Result(status: -1, stdout: "", stderr: "empty command")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = args
        process.environment = childEnvironment()
        if let cwd { process.currentDirectoryURL = cwd }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let inPipe: Pipe? = stdin != nil ? Pipe() : nil
        if let inPipe { process.standardInput = inPipe }

        let collector = OutputCollector()
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "andross.shell.read", attributes: .concurrent)
        group.enter()
        queue.async {
            collector.setOut(outPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        queue.async {
            collector.setErr(errPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }

        do {
            try process.run()
        } catch {
            return Result(status: -1, stdout: "", stderr: "\(first): \(error.localizedDescription)")
        }
        
        if let inPipe, let stdin {
            inPipe.fileHandleForWriting.write(Data(stdin.utf8))
            try? inPipe.fileHandleForWriting.close()
        }
        if let timeout {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
        process.waitUntilExit()
        group.wait()

        return Result(
            status: process.terminationStatus,
            stdout: collector.outString,
            stderr: collector.errString
        )
    }

    private static let ansiRegex =
        try! NSRegularExpression(pattern: "\u{001B}\\[[0-9;?]*[ -/]*[@-~]")

    static func cleanLine(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\r", with: "")
        t = ansiRegex.stringByReplacingMatches(
            in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
        let scalars = t.unicodeScalars.filter { sc in
            !(sc.value >= 0x2800 && sc.value <= 0x28FF) && (sc.value >= 0x20 || sc.value == 9)
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
    }

    /// Run a command and stream output line-by-line to UI.
    @discardableResult
    public static func runStreaming(
        _ args: [String], cwd: URL? = nil, stdin: String? = nil,
        onLine: @escaping @Sendable (_ text: String, _ transient: Bool) -> Void
    ) -> Result {
        guard let first = args.first else {
            return Result(status: -1, stdout: "", stderr: "empty command")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = args
        process.environment = childEnvironment()
        if let cwd { process.currentDirectoryURL = cwd }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let inPipe: Pipe? = stdin != nil ? Pipe() : nil
        if let inPipe { process.standardInput = inPipe }

        let acc = OutputCollector()
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "andross.shell.stream", attributes: .concurrent)

        func pump(_ handle: FileHandle, isErr: Bool) {
            group.enter()
            queue.async {
                var lineBuf = Data()
                func flush(transient: Bool) {
                    let text = cleanLine(String(decoding: lineBuf, as: UTF8.self))
                    lineBuf.removeAll(keepingCapacity: true)
                    if !text.isEmpty { onLine(text, transient) }
                }
                while case let chunk = handle.availableData, !chunk.isEmpty {
                    if isErr { acc.appendErr(chunk) } else { acc.appendOut(chunk) }
                    for byte in chunk {
                        switch byte {
                        case 0x0A: flush(transient: false)
                        case 0x0D: flush(transient: true)
                        default: lineBuf.append(byte)
                        }
                    }
                }
                flush(transient: false)
                group.leave()
            }
        }

        do {
            try process.run()
        } catch {
            return Result(status: -1, stdout: "", stderr: "\(first): \(error.localizedDescription)")
        }
        if let inPipe, let stdin {
            inPipe.fileHandleForWriting.write(Data(stdin.utf8))
            try? inPipe.fileHandleForWriting.close()
        }
        pump(outPipe.fileHandleForReading, isErr: false)
        pump(errPipe.fileHandleForReading, isErr: true)
        process.waitUntilExit()
        group.wait()
        return Result(status: process.terminationStatus, stdout: acc.outString, stderr: acc.errString)
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()

    func setOut(_ d: Data) { lock.lock(); out = d; lock.unlock() }
    func setErr(_ d: Data) { lock.lock(); err = d; lock.unlock() }
    func appendOut(_ d: Data) { lock.lock(); out.append(d); lock.unlock() }
    func appendErr(_ d: Data) { lock.lock(); err.append(d); lock.unlock() }

    var outString: String { lock.lock(); defer { lock.unlock() }; return String(decoding: out, as: UTF8.self) }
    var errString: String { lock.lock(); defer { lock.unlock() }; return String(decoding: err, as: UTF8.self) }
}
