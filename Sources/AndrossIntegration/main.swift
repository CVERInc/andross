import Foundation
import AndrossCore

// Integration harness (not a product CLI): boots a real AVD headless and
// drives the full identity lifecycle through AndrossCore, the same code
// paths the GUI uses. Exits non-zero on the first failure.
//
// It creates and erases identities, so it never picks a phone by itself — the
// first one on this Mac may be the one somebody's accounts live in. Name a
// throwaway phone, one way or the other:
//
//   ANDROSS_IT_AVD=<name>         boot this phone, test it, shut it down
//   ANDROSS_IT_SERIAL=<serial>    test this already-running phone, leave it on
//
// Run via: ANDROSS_IT_AVD=scratch ./scripts/test.sh integration

let manager = EmulatorManager.shared
var bootedByUs = false

@MainActor func cleanup() {
    if bootedByUs {
        _ = manager.stopAll()
    }
}

@MainActor func fail(_ message: String) -> Never {
    print("✗ \(message)")
    cleanup()
    exit(1)
}

@MainActor func pass(_ message: String) {
    print("✓ \(message)")
}

/// Poll until `condition` is true or the timeout elapses.
@MainActor func waitFor(_ what: String, timeoutSeconds: Int = 30, condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
    while Date() < deadline {
        if condition() { return true }
        Thread.sleep(forTimeInterval: 2)
    }
    print("… timed out waiting for \(what)")
    return false
}

// 0. Preconditions
guard manager.emulatorInstalled else {
    fail("emulator engine not installed (\(manager.emulatorPath))")
}
let env = ProcessInfo.processInfo.environment
let serial: String
if let attached = env["ANDROSS_IT_SERIAL"] {
    guard manager.waitForBoot(serial: attached, timeoutSeconds: 60) else {
        fail("\(attached) is not a booted phone")
    }
    serial = attached
    pass("attached to \(serial)")
} else {
    let avds = manager.listAVDs()
    guard let avd = env["ANDROSS_IT_AVD"], avds.contains(avd) else {
        fail("set ANDROSS_IT_AVD to a throwaway phone (found: \(avds.joined(separator: ", ")))")
    }
    guard manager.connectedEmulators().isEmpty else {
        fail("an emulator is already running — stop it before the integration run")
    }

    // 1. Boot headless
    guard manager.startAVD(name: avd, headless: true) else {
        fail("startAVD failed to spawn the emulator process")
    }
    bootedByUs = true
    pass("emulator process spawned (headless), waiting for boot…")

    guard let booted = manager.waitForBootedEmulator(timeoutSeconds: 300) else {
        fail("device did not finish booting within 5 minutes")
    }
    serial = booted
    pass("booted: \(serial)")

    // 2. Running AVD mapping
    let running = manager.runningAVDs()
    guard running.contains(where: { $0.serial == serial && $0.avdName == avd }) else {
        fail("runningAVDs() did not map \(serial) → \(avd); got \(running)")
    }
    pass("runningAVDs maps \(serial) → \(avd)")
}

// 3. User listing (+ clean up leftovers from earlier aborted runs)
var usersBefore = manager.listUsers(serial: serial)
guard usersBefore.contains(where: { $0.userId == 0 }) else {
    fail("owner user (0) not found in: \(usersBefore)")
}
for leftover in usersBefore where leftover.name.hasPrefix("andross it") {
    if manager.deleteUser(serial: serial, id: leftover.userId) {
        print("… removed leftover test identity \(leftover.userId) from an earlier run")
    }
}
usersBefore = manager.listUsers(serial: serial)
pass("listUsers: \(usersBefore.map { "\($0.userId):\($0.name)" }.joined(separator: ", "))")

guard !usersBefore.contains(where: \.isProfile) else {
    fail("this phone already has a profile — use a throwaway phone")
}

// 4. The first identity is a profile: running beside the owner, who stays in front
let profileName = "andross it's 工作"
guard let profile = manager.createUser(serial: serial, name: profileName) else {
    fail("createUser failed")
}
guard let listed = manager.listUsers(serial: serial).first(where: { $0.userId == profile.userId }),
      listed.name == profileName, listed.isProfile, listed.isRunning else {
    fail("expected a running profile named '\(profileName)'; got \(manager.listUsers(serial: serial))")
}
guard manager.currentUserId(serial: serial) == 0 else {
    fail("creating a profile must not take the owner out of front")
}
pass("profile '\(profileName)' (\(profile.userId)) runs alongside the owner")

// 4b. Two copies of one app, alive at the same time
if let pkg = manager.listThirdPartyPackages(serial: serial, userId: 0).first {
    guard manager.cloneApp(serial: serial, packageName: pkg, toUser: profile.userId) else {
        fail("cloneApp(\(pkg) → profile) failed")
    }
    for userId in [0, profile.userId, 0] {
        guard manager.launchUntilForeground(serial: serial, packageName: pkg, userId: userId) else {
            fail("user \(userId)'s \(pkg) never came to the front")
        }
    }
    let ps = Shell.run([manager.adbPath, "-s", serial, "shell", "ps -A -o USER,NAME"]).stdout
    let owners = ps.components(separatedBy: .newlines)
        .filter { $0.hasSuffix(" " + pkg) }
        .compactMap { $0.split(separator: "_").first.map(String.init) }
    guard Set(owners) == ["u0", "u\(profile.userId)"] else {
        fail("expected both copies of \(pkg) alive, saw \(owners)")
    }
    pass("both copies of \(pkg) open on request and stay alive together")
} else {
    print("… no third-party app on owner; side-by-side step skipped")
}

// 5. A second identity falls back to a full user; switch to it
let testUserName = "andross it two"
guard let second = manager.createUser(serial: serial, name: testUserName), !second.isProfile else {
    fail("a second identity should be a full user")
}
let newId = second.userId
pass("second identity '\(testUserName)' is a full user (\(newId))")

guard manager.switchUser(serial: serial, id: newId) else {
    fail("switchUser(\(newId)) command failed")
}
guard waitFor("foreground user == \(newId)", timeoutSeconds: 60,
              condition: { manager.currentUserId(serial: serial) == newId }) else {
    fail("foreground user never became \(newId)")
}
pass("switched foreground to identity \(newId)")

// 5b. Optional: install a real APK (owner-only) to exercise the install and
// clone paths end-to-end. Set ANDROSS_IT_APK=/path/to/test.apk to enable.
if let apkPath = ProcessInfo.processInfo.environment["ANDROSS_IT_APK"] {
    guard FileManager.default.fileExists(atPath: apkPath) else {
        fail("ANDROSS_IT_APK set but file missing: \(apkPath)")
    }
    guard manager.installAPK(serial: serial, path: apkPath, userId: 0,
                             onLine: { line, _ in print("  · \(line)") }) else {
        fail("installAPK failed for \(apkPath)")
    }
    pass("installed test APK for owner only")
}

// 6. Package listing + clone (only if a third-party app exists on owner)
let ownerPackages = manager.listThirdPartyPackages(serial: serial, userId: 0)
pass("owner third-party packages: \(ownerPackages.isEmpty ? "(none)" : ownerPackages.joined(separator: ", "))")

if let pkg = ownerPackages.first {
    guard manager.cloneApp(serial: serial, packageName: pkg, toUser: newId) else {
        fail("cloneApp(\(pkg) → user \(newId)) failed")
    }
    let cloned = manager.listThirdPartyPackages(serial: serial, userId: newId)
    guard cloned.contains(pkg) else {
        fail("\(pkg) not visible to user \(newId) after clone; saw \(cloned)")
    }
    pass("cloned \(pkg) into identity \(newId) and verified visibility")

    if let stats = manager.getAppStorageStats(serial: serial, packageName: pkg, userId: newId) {
        let data = stats.dataSize.map { "\($0)B" } ?? "n/a"
        pass("storage stats for \(pkg): apk=\(stats.apkSize)B data=\(data)")
        guard stats.apkSize > 0 else { fail("apkSize should be > 0") }
    } else {
        fail("getAppStorageStats returned nil for \(pkg)")
    }
} else {
    print("… no third-party app on owner; clone/storage steps skipped (fresh image)")
}

// 7. Delete the test identity while it is still in the foreground —
// exercises deleteUser's switch-away-first safety path.
guard manager.deleteUser(serial: serial, id: newId) else {
    fail("deleteUser(\(newId)) failed")
}
guard waitFor("identity \(newId) removed", timeoutSeconds: 30,
              condition: { !manager.listUsers(serial: serial).contains { $0.userId == newId } }) else {
    fail("identity \(newId) still present after deletion")
}
pass("test identity \(newId) deleted")
guard manager.deleteUser(serial: serial, id: profile.userId),
      waitFor("profile removed", condition: { !manager.listUsers(serial: serial).contains { $0.isProfile } }) else {
    fail("profile \(profile.userId) still present after deletion")
}
pass("profile \(profile.userId) deleted")

// 8. Guard: deleting owner must be refused
guard manager.deleteUser(serial: serial, id: 0) == false else {
    fail("deleteUser(0) must be refused")
}
pass("owner deletion correctly refused")

// 8b. Remove the test APK again if we installed one.
if ProcessInfo.processInfo.environment["ANDROSS_IT_APK"] != nil,
   let pkg = ProcessInfo.processInfo.environment["ANDROSS_IT_APK_PKG"] {
    guard manager.uninstallPackage(serial: serial, packageName: pkg) else {
        fail("uninstallPackage(\(pkg)) failed")
    }
    pass("test APK \(pkg) uninstalled")
}

// 9. Shutdown — only of a phone we booted
guard bootedByUs else {
    print("\n✓ integration suite passed")
    exit(0)
}
let stopped = manager.stopAll()
guard stopped >= 1 else { fail("stopAll reported nothing to stop") }
guard waitFor("emulator shutdown", timeoutSeconds: 60,
              condition: { manager.connectedEmulators().isEmpty }) else {
    fail("emulator still registered with adb after stopAll")
}
bootedByUs = false
pass("emulator shut down cleanly")

print("\n✓ integration suite passed")
