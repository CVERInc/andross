import Foundation

// MARK: - Identity (user profile) sandboxes & packages
//
// An identity is an Android user, in one of two shapes:
//
//   profile   — lives alongside the owner (Android's "work profile" type). Both
//               run at once, on one home screen, with separate app data, photos
//               and contacts. Android allows one per phone.
//   full user — a separate session behind `am switch-user`; one in front at a
//               time. What every identity was before, and what any beyond the
//               first profile still is.
//
// All commands are pinned to an explicit device serial.

extension EmulatorManager {
    public struct AndroidUser: Sendable, Identifiable, Hashable {
        public var id: Int { userId }
        public let userId: Int
        public let name: String
        public let isRunning: Bool
        /// Runs alongside the owner rather than being switched to.
        public let isProfile: Bool

        public init(userId: Int, name: String, isRunning: Bool, isProfile: Bool = false) {
            self.userId = userId
            self.name = name
            self.isRunning = isRunning
            self.isProfile = isProfile
        }
    }

    /// Retrieve all user profile identities from the given device.
    public func listUsers(serial: String) -> [AndroidUser] {
        let result = adb(serial, ["shell", "pm", "list", "users"])
        guard result.ok else { return [] }
        return AndrossParse.users(from: result.stdout).map {
            AndroidUser(userId: $0.userId, name: $0.name, isRunning: $0.isRunning, isProfile: $0.isProfile)
        }
    }

    /// The user id whose UI is currently in the foreground.
    public func currentUserId(serial: String) -> Int {
        let result = adb(serial, ["shell", "am", "get-current-user"])
        guard result.ok else { return 0 }
        return Int(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    /// Create a new identity: a profile alongside the owner when the phone still
    /// has room for one, otherwise a full user to switch to.
    @discardableResult
    public func createUser(serial: String, name: String) -> AndroidUser? {
        let shapes: [(isProfile: Bool, options: [String])] = [
            (true, ["--profileOf", "0", "--user-type", "android.os.usertype.profile.MANAGED"]),
            (false, []),
        ]
        for shape in shapes {
            let result = adb(serial, ["shell", "pm", "create-user"] + shape.options + [Shell.quoted(name)])
            guard result.ok,
                  let userId = AndrossParse.createdUserId(from: result.stdout) else { continue }
            let started = adb(serial, ["shell", "am", "start-user", "-w", "\(userId)"]).ok
            return AndroidUser(userId: userId, name: name, isRunning: started, isProfile: shape.isProfile)
        }
        return nil
    }

    /// Switch the foreground UI to the specified identity.
    @discardableResult
    public func switchUser(serial: String, id: Int) -> Bool {
        adb(serial, ["shell", "am", "switch-user", "\(id)"]).ok
    }

    /// How many profiles this Android will hold, from `pm get-max-users`
    /// ("Maximum supported users: 4").
    public func maxProfiles(serial: String) -> Int? {
        let result = adb(serial, ["shell", "pm", "get-max-users"])
        guard result.ok else { return nil }
        return AndrossParse.maxUsers(from: result.stdout)
    }

    /// Turns off Android's "… pasted from your clipboard" line, which is its
    /// "Show clipboard access" switch under Privacy. Text that is more than
    /// keys can type goes in over the clipboard (`ScrcpyControl.textInjection`),
    /// and Android says so every time: once for each message typed with the
    /// Mac's input method.
    ///
    /// For the first profile only. That is the clipboard the text is put on;
    /// a profile that runs alongside the first follows the first one's
    /// setting (measured); and one that takes turns does not get the text at
    /// all (finding 42), so turning its notice off would cost it the warning
    /// and give nothing back.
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

    /// Put a profile in front. `-w` asks Android to answer only once the
    /// switch is done; the loop after it covers an Android that answers early.
    /// Even so, callers open the app until it is seen in front: an app opened
    /// while profiles are still changing places opens for nobody. Measured at
    /// about 5 s for a profile that had never been in front, 1 s for one that had.
    @discardableResult
    public func bringForward(serial: String, userId: Int, timeout: TimeInterval = 20) -> Bool {
        if currentUserId(serial: serial) == userId { return true }
        adb(serial, ["shell", "am", "start-user", "-w", "\(userId)"])
        // A profile nobody walked through Android's welcome screens counts as
        // not set up, and Android then ignores the Home key in it: the app
        // could never be left, and an app left in front takes itself as read.
        // andross's profiles hold apps; there is nothing to set up.
        if userId != 0 {
            adb(serial, ["shell", "settings", "put", "--user", "\(userId)", "secure", "user_setup_complete", "1"])
            // The first profile has no lock screen on these phones; a new one
            // gets one, and it comes up at every switch, in front of the app
            // that was asked for. Make them alike.
            adb(serial, ["shell", "locksettings", "set-disabled", "--user", "\(userId)", "true"])
        }
        guard adb(serial, ["shell", "am", "switch-user", "-w", "\(userId)"]).ok
                || switchUser(serial: serial, id: userId) else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if currentUserId(serial: serial) == userId {
                adb(serial, ["shell", "wm", "dismiss-keyguard"])
                return true
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
        return false
    }

    /// Remove the specified identity sandbox and its data.
    ///
    /// Android refuses to remove the foreground user, so if the target is
    /// currently in front we switch back to the owner first and wait for the
    /// switch to land (freshly-provisioned identities can take a while).
    @discardableResult
    public func deleteUser(serial: String, id: Int) -> Bool {
        guard id != 0 else { return false } // user 0 is the system owner

        if currentUserId(serial: serial) == id {
            let deadline = Date().addingTimeInterval(120)
            while Date() < deadline, currentUserId(serial: serial) != 0 {
                adb(serial, ["shell", "am", "switch-user", "0"])
                Thread.sleep(forTimeInterval: 2)
            }
            guard currentUserId(serial: serial) == 0 else { return false }
        }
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
        // A profile may be stopped; its apps can't open until it is running.
        if let userId, userId != 0 {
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
