import CryptoKit
import Foundation

/// One downloadable piece of Android, as Google's package list describes it.
public struct AndroidPackage: Sendable, Equatable {
    /// Google's name for it: `emulator`, `platform-tools`, or
    /// `system-images;android-34;google_apis_playstore;arm64-v8a`.
    public let path: String
    /// Which of the list's licences covers it.
    public let licenseId: String?
    public let size: Int64
    public let sha1: String
    /// File name of the archive, beside the list it was read from.
    public let file: String
    /// The oldest `emulator` this package runs on, when the list names one.
    public let minimumEmulator: [Int]?

    public init(path: String, licenseId: String?, size: Int64, sha1: String, file: String,
                minimumEmulator: [Int]? = nil) {
        self.path = path
        self.licenseId = licenseId
        self.size = size
        self.sha1 = sha1
        self.file = file
        self.minimumEmulator = minimumEmulator
    }

    /// Where it lives under the Android folder: the name, with `/` for `;`.
    public var folder: String { path.replacingOccurrences(of: ";", with: "/") }
}

/// What has to be downloaded before a phone can be made, and the terms
/// Google attaches to it.
public struct AndroidDownloadPlan: Sendable {
    public struct Item: Sendable {
        public let package: AndroidPackage
        public let url: URL
    }
    public var items: [Item] = []
    /// The licence texts those packages name, each once, in order.
    public var licenses: [String] = []

    public init() {}
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.package.size } }

    /// Room the download takes once unpacked. Measured 2026-12-25 for
    /// Android 14 with Google Play: 1.99 GB of archives became 4.4 GB, and
    /// the largest archive is gone again before the rest would need its room.
    public var unpackedBytes: Int64 { totalBytes * 22 / 10 }

    /// True when a part of Android that is already here gets replaced.
    public func replaces(_ path: String) -> Bool { items.contains { $0.package.path == path } }
}

/// Why a package did not arrive.
public enum AndroidInstallFailure: Sendable {
    /// The download stopped; what arrived is kept for the next try.
    case stopped
    /// All of it arrived and it is not the file Google's list describes.
    case notAsListed
    case couldNotUnpack

    public var sentence: String {
        switch self {
        case .stopped:
            return "The download stopped. Check the network connection and the free space, then try again; it carries on from where it stopped."
        case .notAsListed:
            return "What arrived isn't the file Google lists, so none of it was used. Try again."
        case .couldNotUnpack:
            return "Android arrived but couldn't be unpacked. Check the free space and try again."
        }
    }
}

public enum AndroidPlanResult: Sendable {
    case plan(AndroidDownloadPlan)
    /// Google's list could not be read.
    case unreachable
    /// The list was read and does not offer this.
    case notOffered(String)
}

extension AndrossParse {
    /// The stable release of one package in a Google package list
    /// (`repository2-3.xml`, `sys-img2-3.xml`), for an Apple-silicon Mac.
    ///
    /// The list carries every channel side by side — the first `emulator` in
    /// it is usually a preview — and one archive per kind of computer.
    public static func androidPackage(named path: String, in xml: String) -> AndroidPackage? {
        guard let stable = firstGroup(#"<channel id="([^"]+)">stable</channel>"#, in: xml) else { return nil }
        var best: (revision: [Int], package: AndroidPackage)?
        for body in groups(#"<remotePackage path="\#(NSRegularExpression.escapedPattern(for: path))"[^>]*>(.*?)</remotePackage>"#, in: xml) {
            guard firstGroup(#"<channelRef ref="([^"]+)""#, in: body) == stable else { continue }
            let revision = firstGroup(#"<revision>(.*?)</revision>"#, in: body).map(numbers) ?? []
            let minimumEmulator = firstGroup(#"<dependency path="emulator">(.*?)</dependency>"#, in: body).map(numbers)
            for archive in groups(#"<archive>(.*?)</archive>"#, in: body) {
                // An archive that names no computer is for all of them.
                if let os = firstGroup(#"<host-os>([^<]+)"#, in: archive), os != "macosx" { continue }
                if let arch = firstGroup(#"<host-arch>([^<]+)"#, in: archive), arch != "aarch64" { continue }
                guard let size = firstGroup(#"<size>(\d+)"#, in: archive).flatMap({ Int64($0) }),
                      let sha1 = firstGroup(#"<checksum type="sha1">([0-9a-f]{40})"#, in: archive),
                      let file = firstGroup(#"<url>([^<]+)"#, in: archive),
                      !file.contains("/"), !file.hasPrefix(".") else { continue }
                let package = AndroidPackage(path: path,
                                             licenseId: firstGroup(#"<uses-license ref="([^"]+)""#, in: body),
                                             size: size, sha1: sha1, file: file,
                                             minimumEmulator: minimumEmulator)
                if best.map({ $0.revision.lexicographicallyPrecedes(revision) }) ?? true {
                    best = (revision, package)
                }
                break
            }
        }
        return best?.package
    }

    /// The text of one licence in a Google package list.
    public static func androidLicense(id: String, in xml: String) -> String? {
        firstGroup(#"<license id="\#(NSRegularExpression.escapedPattern(for: id))"[^>]*>(.*?)</license>"#, in: xml)
            .map { text in
                [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")]
                    .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
    }

    /// `37.3.10`, from `<major>37</major><minor>3</minor><micro>10</micro>`.
    private static func numbers(_ revision: String) -> [Int] {
        groups(#">(\d+)<"#, in: revision).compactMap { Int($0) }
    }

    /// The version in a package's own `source.properties`: `Pkg.Revision=37.3.10`.
    public static func packageRevision(from properties: String) -> [Int]? {
        firstGroup(#"Pkg\.Revision\s*=\s*([0-9.]+)"#, in: properties)
            .map { $0.split(separator: ".").compactMap { Int($0) } }
    }

    /// How much a phone may hold, from the `disk.dataPartition.size` line of
    /// its settings: `10G`, `800M`, or a plain number of bytes.
    public static func storageBytes(fromSettings settings: String) -> Int64? {
        guard let value = firstGroup(#"(?m)^disk\.dataPartition\.size\s*=\s*(\d+\s*[KMGkmg]?)"#, in: settings)?
            .replacingOccurrences(of: " ", with: ""), let number = Int64(value.prefix { $0.isNumber }) else { return nil }
        switch value.last?.lowercased() {
        case "g": return number << 30
        case "m": return number << 20
        case "k": return number << 10
        default: return number
        }
    }

    /// `system-images/android-34/google_apis_playstore/arm64-v8a`, the line a
    /// phone's settings name its Android by, as the kind and the level.
    public static func androidKind(fromSysdir sysdir: String) -> (tag: String, apiLevel: Int)? {
        let parts = sysdir.split(separator: "/").map(String.init)
        guard parts.count >= 4, parts[0] == "system-images", parts[1].hasPrefix("android-"),
              let level = Int(parts[1].dropFirst("android-".count)), parts[3] == "arm64-v8a" else { return nil }
        return (parts[2], level)
    }

    private static func groups(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: whole).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    private static func firstGroup(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    /// The settings file of a new phone.
    ///
    /// Google's own tool writes 141 lines for a Pixel 6; started side by
    /// side, a phone made from these lines came up with the same hardware as
    /// one made by that tool. The lines after the screen size are the ones
    /// that differed when left out — without `hw.mainKeys=no` Android hides
    /// its navigation bar.
    public static func phoneSettings(displayName: String, apiLevel: Int, tag: String,
                                     width: Int, height: Int, density: Int,
                                     storageGiB: Int = EmulatorManager.defaultStorageGiB) -> String {
        var lines = [
            "avd.ini.encoding=UTF-8",
            "abi.type=arm64-v8a",
            "hw.cpu.arch=arm64",
            "hw.cpu.ncore=4",
            "hw.ramSize=2G",
            "image.sysdir.1=system-images/android-\(apiLevel)/\(tag)/arm64-v8a/",
            "tag.id=\(tag)",
            "target=android-\(apiLevel)",
            "hw.lcd.width=\(width)",
            "hw.lcd.height=\(height)",
            "hw.lcd.density=\(density)",
            "hw.device.name=pixel_6",
            "hw.mainKeys=no",
            "hw.dPad=no",
            "hw.trackBall=no",
            "hw.keyboard=no",
            "hw.keyboard.lid=yes",
            "disk.dataPartition.size=\(storageGiB)G",
        ]
        if let line = shownNameLine(displayName) { lines.append(line) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The settings line that gives a phone the name people see, or none
    /// for an empty name. One line, whatever was typed: a line break would
    /// start a setting.
    static func shownNameLine(_ typed: String) -> String? {
        let name = typed.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : "avd.ini.displayname=\(name)"
    }

    /// A phone's settings with the name people see changed, and every other
    /// line as it was. An empty name takes the line away, which leaves the
    /// phone showing the name of its folder.
    public static func phoneSettings(_ settings: String, renamedTo typed: String) -> String {
        let key = "avd.ini.displayname"
        var lines = settings.components(separatedBy: "\n")
        let isName: (String) -> Bool = { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(key) else { return false }
            return trimmed.dropFirst(key.count).trimmingCharacters(in: .whitespaces).hasPrefix("=")
        }
        let new = shownNameLine(typed)
        if let at = lines.firstIndex(where: isName) {
            // The first such line is the one that is read; any other goes.
            lines = lines.enumerated().filter { $0.offset == at || !isName($0.element) }.map(\.element)
            if let new { lines[at] = new } else { lines.remove(at: at) }
        } else if let new {
            // Before the empty last piece a final line break leaves.
            let end = lines.last == "" ? lines.count - 1 : lines.count
            lines.insert(new, at: end)
        }
        return lines.joined(separator: "\n")
    }
}

extension EmulatorManager {
    private static let repository = URL(string: "https://dl.google.com/android/repository/")!

    /// Google's list for a kind of Android: the Play Store ones are kept
    /// apart from the plain ones.
    private static func imageList(tag: String) -> URL {
        repository.appendingPathComponent("sys-img/\(tag == "default" ? "android" : tag)/sys-img2-3.xml")
    }

    func imageInstalled(tag: String, apiLevel: Int) -> Bool {
        FileManager.default.fileExists(
            atPath: androidHome + "/system-images/android-\(apiLevel)/\(tag)/arm64-v8a/system.img")
    }

    /// True when this kind of Android cannot run yet without a download.
    public func needsDownload(tag: String, apiLevel: Int) -> Bool {
        !emulatorInstalled || !FileManager.default.fileExists(atPath: adbPath)
            || !imageInstalled(tag: tag, apiLevel: apiLevel)
    }

    public func needsDownload(type: SystemType, apiLevel: Int) -> Bool {
        needsDownload(tag: type.tag, apiLevel: apiLevel)
    }

    /// The version of the `emulator` that is here.
    func installedEmulatorRevision() -> [Int]? {
        (try? String(contentsOfFile: androidHome + "/emulator/source.properties", encoding: .utf8))
            .flatMap(AndrossParse.packageRevision(from:))
    }

    public func downloadPlan(type: SystemType, apiLevel: Int) async -> AndroidPlanResult {
        await downloadPlan(tag: type.tag, apiLevel: apiLevel)
    }

    /// Ask Google what is missing for this kind of Android, how big it is,
    /// and under which terms it comes.
    public func downloadPlan(tag: String, apiLevel: Int) async -> AndroidPlanResult {
        var plan = AndroidDownloadPlan()

        // Nothing is planned whose terms cannot be shown.
        func add(_ path: String, from list: URL, xml: String) -> AndroidPackage? {
            guard let package = AndrossParse.androidPackage(named: path, in: xml),
                  let id = package.licenseId,
                  let text = AndrossParse.androidLicense(id: id, in: xml) else { return nil }
            plan.items.append(.init(package: package,
                                    url: list.deletingLastPathComponent().appendingPathComponent(package.file)))
            if !plan.licenses.contains(text) { plan.licenses.append(text) }
            return package
        }

        var needsEmulator = !emulatorInstalled
        var image: (list: URL, xml: String, path: String)?
        if !imageInstalled(tag: tag, apiLevel: apiLevel) {
            let list = Self.imageList(tag: tag)
            guard let xml = await Self.text(at: list) else { return .unreachable }
            let path = "system-images;android-\(apiLevel);\(tag);arm64-v8a"
            guard let package = AndrossParse.androidPackage(named: path, in: xml) else { return .notOffered(path) }
            // An Android newer than the emulator that is here brings a newer one with it.
            if let minimum = package.minimumEmulator, let have = installedEmulatorRevision(),
               have.lexicographicallyPrecedes(minimum) {
                needsEmulator = true
            }
            image = (list, xml, path)
        }
        let needsTools = !FileManager.default.fileExists(atPath: adbPath)
        if needsEmulator || needsTools {
            let list = Self.repository.appendingPathComponent("repository2-3.xml")
            guard let xml = await Self.text(at: list) else { return .unreachable }
            if needsEmulator, add("emulator", from: list, xml: xml) == nil { return .notOffered("emulator") }
            if needsTools, add("platform-tools", from: list, xml: xml) == nil { return .notOffered("platform-tools") }
        }
        if let image, add(image.path, from: image.list, xml: image.xml) == nil { return .notOffered(image.path) }
        return .plan(plan)
    }

    /// Download what the plan lists and put it in place. Returns why a part
    /// did not arrive, or nil when all of it is there.
    public func download(_ plan: AndroidDownloadPlan,
                         onDownload: @escaping @Sendable (_ done: Int64, _ total: Int64) -> Void,
                         onProgress: @escaping @Sendable (String, Bool) -> Void) async -> AndroidInstallFailure? {
        let total = plan.totalBytes
        var before: Int64 = 0
        for item in plan.items {
            let done = before
            let meter = DownloadMeter()
            let failure = await install(item, onBytes: { bytes in
                if meter.shouldSay(done + bytes) { onDownload(done + bytes, total) }
            }, onUnpack: {
                onProgress("Unpacking Android…", false)
            })
            if let failure {
                onProgress(failure.sentence, false)
                return failure
            }
            before += item.package.size
        }
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: androidHome).appendingPathComponent(".incoming"))
        return nil
    }

    private static func text(at url: URL) async -> String? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Download one package, check it against Google's list, and put it in
    /// place. `onBytes` is told how much of this package has arrived.
    ///
    /// A download that stops is kept and picked up where it stopped; a folder
    /// appears under its final name only once all of it is there.
    func install(_ item: AndroidDownloadPlan.Item, onBytes: @escaping @Sendable (Int64) -> Void,
                 onUnpack: @escaping @Sendable () -> Void) async -> AndroidInstallFailure? {
        let fm = FileManager.default
        let home = URL(fileURLWithPath: androidHome)
        let incoming = home.appendingPathComponent(".incoming")
        let archive = incoming.appendingPathComponent(item.package.file)
        let staging = incoming.appendingPathComponent("unpack-" + item.package.sha1)
        let destination = home.appendingPathComponent(item.package.folder)
        do {
            try fm.createDirectory(at: incoming, withIntermediateDirectories: true)
        } catch { return .stopped }

        let have = (try? fm.attributesOfItem(atPath: archive.path)[.size] as? NSNumber)?.int64Value ?? 0
        if have != item.package.size {
            guard await ResumableDownload.run(from: item.url, to: archive, expecting: item.package.size, onBytes: onBytes)
            else { return .stopped }
        }
        onBytes(item.package.size)
        onUnpack()
        guard Self.sha1(of: archive) == item.package.sha1 else {
            // Not what Google's list describes: nothing of it is kept.
            try? fm.removeItem(at: archive)
            return .notAsListed
        }

        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        guard (try? fm.createDirectory(at: staging, withIntermediateDirectories: true)) != nil,
              Shell.run(["/usr/bin/unzip", "-q", "-o", archive.path, "-d", staging.path]).ok,
              // Every package is one folder; its name inside the archive is
              // not always the name it goes by.
              let top = (try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil))?
                .filter({ $0.hasDirectoryPath }), top.count == 1
        else { return .couldNotUnpack }
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: destination)
            try fm.moveItem(at: top[0], to: destination)
        } catch { return .couldNotUnpack }
        try? fm.removeItem(at: archive)
        return nil
    }

    private static func sha1(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var hash = Insecure.SHA1()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// True when Android is in the folder andross made for it. The place an
    /// earlier version used is one other tools keep Android in too.
    public var androidIsOwn: Bool { androidHome == Self.ownAndroidHome }

    /// How much of a plan's files an earlier try already brought, and so
    /// already holds the room for.
    public func bytesArrived(of plan: AndroidDownloadPlan) -> Int64 {
        let incoming = URL(fileURLWithPath: androidHome).appendingPathComponent(".incoming")
        return plan.items.reduce(0) { sum, item in
            let path = incoming.appendingPathComponent(item.package.file).path
            let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
            return sum + min(size, item.package.size)
        }
    }

    /// Take away the Android andross downloaded, and its folder when nothing
    /// else is left in it. Only in andross's own folder: elsewhere there is
    /// no telling what is whose.
    @discardableResult
    public func removeAndroid() -> Bool {
        guard androidIsOwn else { return false }
        // Its helper keeps running from a file that is about to go.
        if FileManager.default.fileExists(atPath: adbPath) { Shell.run([adbPath, "kill-server"]) }
        let fm = FileManager.default
        let home = URL(fileURLWithPath: androidHome)
        var ok = true
        for name in ["emulator", "platform-tools", "system-images", ".incoming"] {
            let url = home.appendingPathComponent(name)
            guard fm.fileExists(atPath: url.path) else { continue }
            do { try fm.removeItem(at: url) } catch { ok = false }
        }
        // The folder and the one made to hold it, each only when empty.
        for folder in [home, home.deletingLastPathComponent()] {
            guard let left = try? fm.contentsOfDirectory(atPath: folder.path),
                  left.filter({ $0 != ".DS_Store" }).isEmpty else { break }
            try? fm.removeItem(at: folder)
        }
        return ok
    }
}

/// One file fetched over HTTP into a file that may already hold its start.
private final class ResumableDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let handle: FileHandle
    private var received: Int64
    private let onBytes: @Sendable (Int64) -> Void
    private var continuation: CheckedContinuation<Bool, Never>?
    private var accepted = false

    private init(handle: FileHandle, received: Int64, onBytes: @escaping @Sendable (Int64) -> Void) {
        self.handle = handle
        self.received = received
        self.onBytes = onBytes
    }

    static func run(from url: URL, to file: URL, expecting size: Int64,
                    onBytes: @escaping @Sendable (Int64) -> Void) async -> Bool {
        let fm = FileManager.default
        if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: file) else { return false }
        defer { try? handle.close() }
        var have = (try? handle.seekToEnd()).map { Int64($0) } ?? 0
        if have > size {
            // Longer than the whole: not the start of this file.
            try? handle.truncate(atOffset: 0)
            have = 0
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        // The file's own bytes. Left to itself the connection accepts a
        // compressed copy, which Google sends for the largest package; a
        // position in the file is then a position in something else, and
        // carrying on from one fails.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if have > 0 { request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
        let download = ResumableDownload(handle: handle, received: have, onBytes: onBytes)
        let session = URLSession(configuration: .ephemeral, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let finished = await withCheckedContinuation { continuation in
            download.continuation = continuation
            session.dataTask(with: request).resume()
        }
        return finished && download.received == size
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        switch (response as? HTTPURLResponse)?.statusCode {
        case 206:
            accepted = true
        case 200:
            // The whole file again, whatever was asked for.
            try? handle.truncate(atOffset: 0)
            try? handle.seek(toOffset: 0)
            received = 0
            accepted = true
        default:
            accepted = false
        }
        completionHandler(accepted ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try handle.write(contentsOf: data)
            received += Int64(data.count)
            onBytes(received)
        } catch {
            // Usually a full disk; the part that fitted is kept.
            accepted = false
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        continuation?.resume(returning: error == nil && accepted)
        continuation = nil
    }
}

/// Says when a download has moved far enough to be worth another line.
private final class DownloadMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Int64 = -1

    func shouldSay(_ bytes: Int64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard last < 0 || bytes - last >= 5_000_000 else { return false }
        last = bytes
        return true
    }
}
