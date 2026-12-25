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

    public init(path: String, licenseId: String?, size: Int64, sha1: String, file: String) {
        self.path = path
        self.licenseId = licenseId
        self.size = size
        self.sha1 = sha1
        self.file = file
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
            let revision = firstGroup(#"<revision>(.*?)</revision>"#, in: body)
                .map { groups(#">(\d+)<"#, in: $0).compactMap { Int($0) } } ?? []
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
                                             size: size, sha1: sha1, file: file)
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
                                     width: Int, height: Int, density: Int) -> String {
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
            "disk.dataPartition.size=10G",
        ]
        // One line, whatever was typed: a line break would start a setting.
        let name = displayName.components(separatedBy: .newlines).joined(separator: " ")
        if !name.isEmpty { lines.append("avd.ini.displayname=\(name)") }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension EmulatorManager {
    private static let repository = URL(string: "https://dl.google.com/android/repository/")!

    /// Google's list for a kind of Android: the Play Store ones are kept
    /// apart from the plain ones.
    private static func imageList(tag: String) -> URL {
        repository.appendingPathComponent("sys-img/\(tag == "default" ? "android" : tag)/sys-img2-3.xml")
    }

    /// True when making this phone means downloading something first.
    public func needsDownload(type: SystemType, apiLevel: Int) -> Bool {
        !emulatorInstalled || !FileManager.default.fileExists(atPath: adbPath)
            || !installedImageAPILevels(type: type).contains(apiLevel)
    }

    /// Ask Google what is missing for this phone, how big it is, and under
    /// which terms it comes.
    public func downloadPlan(type: SystemType, apiLevel: Int) async -> AndroidPlanResult {
        var plan = AndroidDownloadPlan()
        var licenses: [String] = []

        func add(_ path: String, from list: URL, xml: String) -> Bool {
            guard let package = AndrossParse.androidPackage(named: path, in: xml) else { return false }
            plan.items.append(.init(package: package,
                                    url: list.deletingLastPathComponent().appendingPathComponent(package.file)))
            if let id = package.licenseId, let text = AndrossParse.androidLicense(id: id, in: xml),
               !licenses.contains(text) {
                licenses.append(text)
            }
            return true
        }

        let fm = FileManager.default
        let needsEmulator = !emulatorInstalled
        let needsTools = !fm.fileExists(atPath: adbPath)
        if needsEmulator || needsTools {
            let list = Self.repository.appendingPathComponent("repository2-3.xml")
            guard let xml = await Self.text(at: list) else { return .unreachable }
            if needsEmulator, !add("emulator", from: list, xml: xml) { return .notOffered("emulator") }
            if needsTools, !add("platform-tools", from: list, xml: xml) { return .notOffered("platform-tools") }
        }
        if !installedImageAPILevels(type: type).contains(apiLevel) {
            let list = Self.imageList(tag: type.tag)
            guard let xml = await Self.text(at: list) else { return .unreachable }
            let image = type.sdkImage(apiLevel: apiLevel)
            if !add(image, from: list, xml: xml) { return .notOffered(image) }
        }
        plan.licenses = licenses
        return .plan(plan)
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

    /// Take away what andross downloaded: the three folders, wherever the
    /// Android folder is, and the folder itself when it is andross's own and
    /// nothing else is left in it.
    @discardableResult
    public func removeAndroid() -> Bool {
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
        if androidHome == Self.ownAndroidHome {
            // The folder and the one made to hold it, each only when empty.
            for folder in [home, home.deletingLastPathComponent()] {
                guard let left = try? fm.contentsOfDirectory(atPath: folder.path),
                      left.filter({ $0 != ".DS_Store" }).isEmpty else { break }
                try? fm.removeItem(at: folder)
            }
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
