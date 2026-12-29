import Foundation

// MARK: - Identity (user profile) sandboxes & packages
//
// A phone has two: the first profile, and one that lives alongside it
// (Android's "work profile" type, the only one counted here). Both run at once, on one home screen, with
// separate app data, photos and contacts. Android allows one such per phone,
// and andross makes no other kind.
//
// Android has another kind, a separate user behind `am switch-user`, one in
// front at a time. andross made those too until 2026-12-29 and no longer
// does: it had to know at every moment which one was in front. One that is
// on a phone all the same is not listed, and nothing of it is touched.
// andross never changes which user is in front; it only reads which is
// (`currentUserId`), to say so when it is not the first.
//
// All commands are pinned to an explicit device serial.

extension EmulatorManager {
    public struct AndroidUser: Sendable, Identifiable, Hashable {
        public var id: Int { userId }
        public let userId: Int
        public let name: String
        public let isRunning: Bool

        public init(userId: Int, name: String, isRunning: Bool) {
            self.userId = userId
            self.name = name
            self.isRunning = isRunning
        }
    }

    /// The phone's profiles: the first, and what runs alongside it.
    public func listUsers(serial: String) -> [AndroidUser] {
        let result = adb(serial, ["shell", "pm", "list", "users"])
        guard result.ok else { return [] }
        return AndrossParse.profiles(from: result.stdout).map {
            AndroidUser(userId: $0.userId, name: $0.name, isRunning: $0.isRunning)
        }
    }

    /// The Android user whose screen is in front: 0, unless somebody made
    /// another in Android itself and went to it.
    public func currentUserId(serial: String) -> Int {
        let result = adb(serial, ["shell", "am", "get-current-user"])
        guard result.ok else { return 0 }
        return Int(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    /// Make the profile that runs alongside the first. Android has room for
    /// one; nil when it says no, which it does when the phone has one.
    @discardableResult
    public func createUser(serial: String, name: String) -> AndroidUser? {
        let result = adb(serial, ["shell", "pm", "create-user", "--profileOf", "0",
                                  "--user-type", "android.os.usertype.profile.MANAGED", Shell.quoted(name)])
        guard result.ok, let userId = AndrossParse.createdUserId(from: result.stdout) else { return nil }
        let started = adb(serial, ["shell", "am", "start-user", "-w", "\(userId)"]).ok
        return AndroidUser(userId: userId, name: name, isRunning: started)
    }

    /// Turns off Android's "… pasted from your clipboard" line, which is its
    /// "Show clipboard access" switch under Privacy. Text that is more than
    /// keys can type goes in over the clipboard (`ScrcpyControl.textInjection`),
    /// and Android says so every time: once for each message typed with the
    /// Mac's input method.
    ///
    /// For the first profile only. That is the clipboard the text is put on,
    /// and a profile that runs alongside the first follows the first one's
    /// setting (measured).
    ///
    /// The cost: Android is also silent about clipboard reads andross has no
    /// part in, and stays so after andross has quit. Turned on again by hand,
    /// it is off again the next time the phone's screen is shown and andross
    /// uses the clipboard.
    @discardableResult
    public func quietPasteNotice(serial: String) -> Bool {
        adb(serial, ["shell", "settings", "put", "--user", "0", "secure",
                     "clipboard_show_access_notifications", "0"], timeout: 5).ok
    }

    /// Erase a profile and everything in it. A profile alongside the first is
    /// never the one in front, so there is nothing to move out of the way.
    @discardableResult
    public func deleteUser(serial: String, id: Int) -> Bool {
        guard id != 0 else { return false } // Android keeps its first profile
        return adb(serial, ["shell", "pm", "remove-user", "\(id)"]).ok
    }

    /// Enable an app already installed on the device for another identity —
    /// no re-download, the APK is shared and the data is per-identity.
    @discardableResult
    public func cloneApp(serial: String, packageName: String, toUser userId: Int) -> Bool {
        adb(serial, ["shell", "pm", "install-existing", "--user", "\(userId)", packageName]).ok
    }

    /// Launch an app — for the foreground identity, or for `userId`'s copy of it.
    /// Resolves the app's launcher activity and starts it directly with
    /// `am start` — monkey aborts (exit 251) on freshly booted devices.
    @discardableResult
    public func launchApp(serial: String, packageName: String, userId: Int? = nil) -> Bool {
        let asUser = userId.map { ["--user", "\($0)"] } ?? []
        if let userId, userId != 0 {
            // Only for a profile of this phone as it is now. A tile kept
            // from an earlier time can name an Android user that is gone, or
            // one andross leaves alone: that one is not to be started.
            guard listUsers(serial: serial).contains(where: { $0.userId == userId }) else { return false }
            // A profile may be stopped; its apps can't open until it is running.
            adb(serial, ["shell", "am", "start-user", "-w", "\(userId)"])
        }
        let resolve = adb(serial, ["shell", "cmd", "package", "resolve-activity", "--brief"] + asUser + [
                                   "-a", "android.intent.action.MAIN",
                                   "-c", "android.intent.category.LAUNCHER", packageName])
        if resolve.ok, let component = AndrossParse.resolvedComponent(from: resolve.stdout) {
            return adb(serial, ["shell", "am", "start"] + asUser + ["-n", component]).ok
        }
        // Fallback when resolution fails (e.g. unusual manifest). monkey can't be
        // told which user to act as, so it must never stand in for a second
        // identity: it would open the owner's copy instead.
        guard userId == nil || userId == 0 else { return false }
        return adb(serial, ["shell", "monkey", "-p", packageName,
                            "-c", "android.intent.category.LAUNCHER", "1"]).ok
    }

    /// Launch an app and retry until it is actually in the foreground.
    ///
    /// `sys.boot_completed` flips before the package manager is fully ready,
    /// so a single `am start` right after boot often no-ops. Retry a bounded
    /// number of times, letting the device settle between attempts, and
    /// confirm via the focused package. Returns true once the app is in front.
    @discardableResult
    public func launchUntilForeground(serial: String, packageName: String,
                                      userId: Int? = nil,
                                      attempts: Int = 8,
                                      settleSeconds: TimeInterval = 2) -> Bool {
        for _ in 0..<max(attempts, 1) {
            _ = launchApp(serial: serial, packageName: packageName, userId: userId)
            Thread.sleep(forTimeInterval: settleSeconds)
            if isForeground(serial: serial, packageName: packageName, userId: userId) {
                return true
            }
        }
        return false
    }

    /// Remove one profile's copy of an app, with what it kept. Other
    /// profiles keep theirs. Android answers "Success" in words; adb's own
    /// status does not tell.
    public func removeApp(serial: String, packageName: String, userId: Int) -> Bool {
        let answer = adb(serial, ["shell", "pm", "uninstall", "--user", "\(userId)", Shell.quoted(packageName)])
        return answer.ok && answer.stdout.contains("Success")
    }

    /// Fully uninstall a package from the device (all identities).
    @discardableResult
    public func uninstallPackage(serial: String, packageName: String) -> Bool {
        adb(serial, ["uninstall", packageName]).ok
    }

    /// List third-party (user-installed) packages visible to the given identity.
    public func listThirdPartyPackages(serial: String, userId: Int) -> [String] {
        let result = adb(serial, ["shell", "pm", "list", "packages", "-3", "--user", "\(userId)"])
        guard result.ok else { return [] }
        return AndrossParse.packageNames(from: result.stdout)
    }

    // MARK: - Storage stats

    public struct AppStorageStats: Sendable, Codable, Hashable {
        public let packageName: String
        public let apkSize: Int64
        /// nil when the device denies access (data dirs need root on
        /// Google Play images) — display as unavailable, never as 0.
        public let dataSize: Int64?
        public let cacheSize: Int64?

        public var totalKnownSize: Int64 { apkSize + (dataSize ?? 0) }

        public init(packageName: String, apkSize: Int64, dataSize: Int64?, cacheSize: Int64?) {
            self.packageName = packageName
            self.apkSize = apkSize
            self.dataSize = dataSize
            self.cacheSize = cacheSize
        }
    }

    /// Get the storage footprint of an app for a given identity.
    public func getAppStorageStats(serial: String, packageName: String, userId: Int) -> AppStorageStats? {
        let pathRes = adb(serial, ["shell", "pm", "path", packageName])
        guard pathRes.ok else { return nil }
        let apkPaths = AndrossParse.apkPaths(from: pathRes.stdout)
        guard !apkPaths.isEmpty else { return nil }

        var apkSize: Int64 = 0
        for path in apkPaths {
            let sizeRes = adb(serial, ["shell", "ls", "-l", path])
            if sizeRes.ok, let bytes = AndrossParse.lsFileSize(from: sizeRes.stdout) {
                apkSize += bytes
            }
        }

        // Data/cache dirs are only readable when adb has root (AOSP images);
        // on Google Play images these honestly come back as unavailable.
        func protectedDirSize(_ path: String) -> Int64? {
            let res = adb(serial, ["shell", "du", "-sk", path])
            guard res.ok else { return nil }
            return AndrossParse.duBytes(from: res.stdout)
        }

        let dataPath = "/data/user/\(userId)/\(packageName)"
        return AppStorageStats(
            packageName: packageName,
            apkSize: apkSize,
            dataSize: protectedDirSize(dataPath),
            cacheSize: protectedDirSize(dataPath + "/cache")
        )
    }
}
