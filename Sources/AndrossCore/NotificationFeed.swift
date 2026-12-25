import Foundation

// MARK: - The phone's notifications, as they happen
//
// Android already writes a line to its event log whenever a notification is
// posted or goes away, so nothing has to be installed on the phone: one `adb
// logcat` stream says *that* something arrived, within a tenth of a second, and
// `cmd notification get` then says what it reads.

/// A notification as the event log announces it — no content yet.
public struct NotificationPost: Equatable, Sendable {
    /// Android's own identity for it; stable across updates.
    public let key: String
    public let packageName: String
    public let userId: Int
    public let flags: Int

    public init(key: String, packageName: String, userId: Int, flags: Int = 0) {
        self.key = key
        self.packageName = packageName
        self.userId = userId
        self.flags = flags
    }

    /// Calls in progress, "running in background" and the header of a stack:
    /// things Android shows but nobody needs to be told about.
    public var isWorthTelling: Bool {
        let ongoing = 0x2, foregroundService = 0x40, groupSummary = 0x200
        return flags & (ongoing | foregroundService | groupSummary) == 0
    }

    /// The app asked for later versions of this one to arrive quietly.
    public var alertsOnlyOnce: Bool { flags & 0x8 != 0 }
}

public enum NotificationEvent: Equatable, Sendable {
    case posted(NotificationPost)
    /// Read, dismissed or withdrawn on the phone.
    case removed(key: String)
}

/// What a batch of posts should become on the Mac.
public enum NotificationDigest: Equatable, Sendable {
    case single(NotificationPost)
    case summary(packageName: String, userId: Int, count: Int)
}

/// Posts that arrive together — after the Mac wakes, mostly — are told as one
/// line per app instead of a volley.
public func digest(_ posts: [NotificationPost], summarizeFrom threshold: Int = 4) -> [NotificationDigest] {
    struct App: Hashable { let packageName: String, userId: Int }
    var order: [App] = []
    var byApp: [App: [NotificationPost]] = [:]
    for post in posts {
        let app = App(packageName: post.packageName, userId: post.userId)
        if byApp[app] == nil { order.append(app) }
        // An update replaces what it updates.
        byApp[app, default: []].removeAll { $0.key == post.key }
        byApp[app, default: []].append(post)
    }
    return order.flatMap { app -> [NotificationDigest] in
        let mine = byApp[app] ?? []
        return mine.count >= threshold
            ? [.summary(packageName: app.packageName, userId: app.userId, count: mine.count)]
            : mine.map(NotificationDigest.single)
    }
}

extension AndrossParse {
    /// One line of `logcat -b events -v epoch`:
    /// `1798177822.567  512  512 I notification_enqueue: [2000,4191,com.app,2020,tag,0,Notification(… flags=0x0 …),0]`
    /// `1798177824.085  512  512 I notification_canceled: [0|com.app|2020|tag|2000,18,…]`
    public static func notificationEvent(from line: String) -> (time: Double, event: NotificationEvent)? {
        guard let time = line.split(separator: " ").first.flatMap({ Double($0) }) else { return nil }

        if let range = line.range(of: "notification_canceled: [") {
            // The tag inside the key may hold commas; the uid that ends the key may not.
            let rest = line[range.upperBound...]
            guard let end = rest.range(of: #"\|\d+,"#, options: .regularExpression) else { return nil }
            return (time, .removed(key: String(rest[..<rest.index(before: end.upperBound)])))
        }

        guard let range = line.range(of: "notification_enqueue: ["),
              let body = line.range(of: ",Notification(", range: range.upperBound..<line.endIndex) else { return nil }
        // uid, pid, package, id, tag (may hold commas), user
        let head = line[range.upperBound..<body.lowerBound].components(separatedBy: ",")
        guard head.count >= 6, let userId = Int(head[head.count - 1]) else { return nil }
        let tag = head[4..<(head.count - 1)].joined(separator: ",")
        var flags = 0
        if let match = line.range(of: #" flags=[^ )]+"#, options: .regularExpression,
                                  range: body.upperBound..<line.endIndex) {
            flags = notificationFlags(from: String(line[match].dropFirst(" flags=".count)))
        }
        let key = "\(userId)|\(head[2])|\(head[3])|\(tag == "NULL" ? "null" : tag)|\(head[0])"
        return (time, .posted(NotificationPost(key: key, packageName: head[2], userId: userId, flags: flags)))
    }

    /// Android 14 and earlier write `0x62`. Android 15 writes
    /// `ONGOING_EVENT|NO_CLEAR|FOREGROUND_SERVICE`, with any bit it has no name
    /// for as a trailing `0x…` (read from its source, `Notification.flagsToString`).
    public static func notificationFlags(from text: String) -> Int {
        let named = ["ONGOING_EVENT": 0x2, "ONLY_ALERT_ONCE": 0x8,
                     "FOREGROUND_SERVICE": 0x40, "GROUP_SUMMARY": 0x200]
        return text.split(separator: "|").reduce(0) { flags, part in
            if part.hasPrefix("0x") { return flags | (Int(part.dropFirst(2), radix: 16) ?? 0) }
            return flags | (named[String(part)] ?? 0)
        }
    }

    /// Title and text out of `cmd notification get <key>`.
    ///
    /// The dump is unescaped, so whoever wrote the message can put lines in it
    /// that look like fields — a second title, say, naming somebody else. When a
    /// field appears twice there is no telling which is real, and nil is the
    /// only safe answer: better "new notification" than the wrong sender.
    public static func notificationContent(from record: String) -> (title: String, text: String)? {
        let lines = record.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        // What a locked screen would show follows under the same field names.
        let end = lines.lastIndex { $0.hasPrefix("  publicNotification=") } ?? lines.count
        let fieldStart = #"^ {8}[A-Za-z][\w.]*="#

        func value(_ name: String) -> String? {
            let starts = lines[..<end].indices.filter { lines[$0].hasPrefix("        \(name)=") }
            guard starts.count == 1, let start = starts.first,
                  let open = lines[start].range(of: #"=\w+ \("#, options: .regularExpression) else { return nil }
            var parts = [String(lines[start][open.upperBound...])]
            for line in lines[(start + 1)..<end] {
                if line == "    }" || line.range(of: fieldStart, options: .regularExpression) != nil { break }
                parts.append(line)
            }
            var text = parts.joined(separator: "\n")
            guard text.hasSuffix(")") else { return nil }
            text.removeLast()
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let title = value("android.title"), let text = value("android.text"),
              !(title.isEmpty && text.isEmpty) else { return nil }
        return (title, text)
    }
}

extension EmulatorManager {
    /// What a notification says; nil once it is gone, or when it can't be read
    /// with certainty.
    public func notificationContent(serial: String, key: String) -> (title: String, text: String)? {
        let result = adb(serial, ["shell", "cmd notification get \(Shell.quoted(key))"])
        guard result.ok else { return nil }
        return AndrossParse.notificationContent(from: result.stdout)
    }
}

/// Follows one phone's notifications until stopped, reconnecting if adb drops.
/// Everything mutable is touched only on `queue`.
public final class NotificationFeed: @unchecked Sendable {
    private let serial: String
    private let onEvent: @Sendable (NotificationEvent) -> Void
    private let queue = DispatchQueue(label: "net.cver.andross.notifications")
    private var process: Process?
    private var buffer = Data()
    private var lastSeen: Double?
    private var stopped = false

    public init(serial: String, onEvent: @escaping @Sendable (NotificationEvent) -> Void) {
        self.serial = serial
        self.onEvent = onEvent
    }

    public func start() { queue.async { self.connect() } }

    public func stop() {
        queue.async {
            self.stopped = true
            self.process?.terminate()
            self.process = nil
        }
    }

    private func connect() {
        guard !stopped, process == nil else { return }
        // From now on, by the phone's own clock — or from where we left off.
        let since = lastSeen.map { String(format: "%.3f", $0) } ?? #""$(date +%s).000""#
        let skipThrough = lastSeen
        buffer = Data()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: EmulatorManager.shared.adbPath)
        process.arguments = ["-s", serial, "shell",
                             "logcat -b events -v epoch -T \(since) -s notification_enqueue:I notification_canceled:I"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            self?.queue.async { self?.receive(data, skipThrough: skipThrough) }
        }
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.queue.asyncAfter(deadline: .now() + 3) {
                self.process = nil
                self.connect()
            }
        }
        do {
            try process.run()
            self.process = process
        } catch {
            queue.asyncAfter(deadline: .now() + 10) { self.connect() }
        }
    }

    private func receive(_ data: Data, skipThrough: Double?) {
        guard !stopped else { return }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            guard let (time, event) = AndrossParse.notificationEvent(from: line) else { continue }
            if let skipThrough, time <= skipThrough { continue }
            lastSeen = max(time, lastSeen ?? 0)
            onEvent(event)
        }
    }
}
