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
// With ANDROSS_IT_MAKE=1 as well, a phone of that name that is not there yet
// is made first and moved to the Trash at the end, passed or failed. A phone
// it made is marked as such inside, so one left by a run that was cut short
// is used again and trashed by the next. A phone it did not make is never
// trashed.
//
// Run via: ANDROSS_IT_AVD=scratch ./scripts/test.sh integration

let manager = EmulatorManager.shared
var bootedByUs = false
var madeByUs: String? = nil

/// The file that says this program made a phone, inside that phone's folder.
func madeMark(_ name: String) -> String {
    NSHomeDirectory() + "/.android/avd/\(name).avd/made-by-andross-integration"
}

@MainActor func cleanup() {
    var off = true
    if bootedByUs {
        _ = manager.stopAll()
        // A phone that is still on holds its files open.
        off = waitFor("emulator shutdown", timeoutSeconds: 60) { manager.connectedEmulators().isEmpty }
        bootedByUs = false
    }
    if let name = madeByUs {
        madeByUs = nil
        guard off else {
            print("… \(name) is still on: left where it is")
            return
        }
        print(manager.deleteAVD(name: name) ? "… \(name) moved to the Trash" : "… \(name) could not be moved to the Trash")
    }
}

/// `adb shell`, for what the test does to Android behind andross's back.
@MainActor @discardableResult func shell(_ serial: String, _ command: String) -> String {
    Shell.run([manager.adbPath, "-s", serial, "shell", command], timeout: 60).stdout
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
    var avds = manager.listAVDs()
    guard manager.connectedEmulators().isEmpty else {
        fail("an emulator is already running — stop it before the integration run")
    }
    if let name = env["ANDROSS_IT_AVD"], env["ANDROSS_IT_MAKE"] == "1" {
        if !manager.phoneNameTaken(name) {
            // Ours to clear away only once it is known to be ours: made here.
            guard await manager.createAVD(name: name, displayName: name, profile: .phonePortrait, onProgress: { _, _ in }) else {
                fail("could not make the phone \(name)")
            }
            madeByUs = name
            guard FileManager.default.createFile(atPath: madeMark(name), contents: nil) else {
                fail("could not mark the phone \(name) as made here")
            }
            avds = manager.listAVDs()
            pass("made the throwaway phone \(name)")
        } else if FileManager.default.fileExists(atPath: madeMark(name)) {
            madeByUs = name
            pass("\(name) was made by an earlier run of this program: used again, and trashed at the end")
        }
    }
    guard let avd = env["ANDROSS_IT_AVD"], avds.contains(avd) else {
        fail("set ANDROSS_IT_AVD to a throwaway phone (found: \(avds.joined(separator: ", ")))")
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
pass("listUsers: \(usersBefore.map { "\($0.userId):\($0.name)" }.joined(separator: ", "))")

/// What Android itself lists, andross's two and any other.
@MainActor func everyUser() -> [(userId: Int, name: String, isRunning: Bool, isWorkProfile: Bool)] {
    AndrossParse.users(from: shell(serial, "pm list users"))
}
// The names this program gives, and no others: what an earlier run left.
let profileName = "andross it's 工作", thirdName = "andross it three", strayName = "andross it stray"
// "andross it two" is what this program called its second user before 2026-12-29.
for leftover in everyUser() where leftover.userId != 0
    && [profileName, thirdName, strayName, "andross it two"].contains(leftover.name) {
    shell(serial, "pm remove-user \(leftover.userId)")
    print("… removed leftover Android user \(leftover.userId) from an earlier run")
}
// Android takes a moment over a removal, so the lists are read again each time.
guard waitFor("leftovers gone", timeoutSeconds: 20, condition: {
    usersBefore = manager.listUsers(serial: serial)
    return usersBefore.count == 1 && everyUser().count == 1
}) else {
    fail("this phone already has a profile or another user — use a throwaway phone")
}

// 4. The profile runs beside the first, which stays in front
guard let profile = manager.createUser(serial: serial, name: profileName) else {
    fail("createUser failed")
}
guard let listed = manager.listUsers(serial: serial).first(where: { $0.userId == profile.userId }),
      listed.name == profileName, listed.isRunning,
      everyUser().first(where: { $0.userId == profile.userId })?.isWorkProfile == true else {
    fail("expected a running profile named '\(profileName)'; got \(manager.listUsers(serial: serial))")
}
guard manager.currentUserId(serial: serial) == 0 else {
    fail("creating a profile must not take the first out of front")
}
pass("profile '\(profileName)' (\(profile.userId)) runs alongside the first")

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
    print("… no third-party app on the first profile; side-by-side step skipped")
}

// 5. A phone has two: a third is refused, and nothing is made in its place
guard manager.createUser(serial: serial, name: thirdName) == nil else {
    fail("a third profile was made")
}
guard everyUser().count == 2 else {
    fail("asking for a third profile left something behind: \(everyUser())")
}
pass("a third profile is refused and Android has the same two as before")

// 5a. An Android user made behind andross's back is not one of the phone's
// profiles.
let strayOutput = shell(serial, "pm create-user \(Shell.quoted(strayName))")
guard let stray = AndrossParse.createdUserId(from: strayOutput) else {
    fail("could not make a separate Android user to test with: \(strayOutput)")
}
guard !manager.listUsers(serial: serial).contains(where: { $0.userId == stray }),
      manager.listUsers(serial: serial).map(\.userId) == [0, profile.userId] else {
    fail("a separate Android user was listed as a profile: \(manager.listUsers(serial: serial))")
}
pass("a separate Android user (\(stray)) is not among the phone's profiles")

shell(serial, "pm remove-user \(stray)")
guard manager.currentUserId(serial: serial) == 0 else {
    fail("the first user is no longer in front, and nothing here asked for that")
}
guard waitFor("the separate user gone", condition: { !everyUser().contains { $0.userId == stray } }) else {
    fail("the separate user \(stray) is still there")
}

// 5b. Optional: install a real APK (first profile only) to exercise the
// install and clone paths end-to-end. Set ANDROSS_IT_APK=/path/to/test.apk.
if let apkPath = ProcessInfo.processInfo.environment["ANDROSS_IT_APK"] {
    guard FileManager.default.fileExists(atPath: apkPath) else {
        fail("ANDROSS_IT_APK set but file missing: \(apkPath)")
    }
    guard manager.installAPK(serial: serial, path: apkPath, userId: 0,
                             onLine: { line, _ in print("  · \(line)") }) else {
        fail("installAPK failed for \(apkPath)")
    }
    pass("installed test APK for the first profile only")
}

// 6. Package listing + clone (only if a third-party app exists on the first)
let ownerPackages = manager.listThirdPartyPackages(serial: serial, userId: 0)
pass("first profile's third-party packages: \(ownerPackages.isEmpty ? "(none)" : ownerPackages.joined(separator: ", "))")

if let pkg = ownerPackages.first {
    guard manager.cloneApp(serial: serial, packageName: pkg, toUser: profile.userId) else {
        fail("cloneApp(\(pkg) → user \(profile.userId)) failed")
    }
    let cloned = manager.listThirdPartyPackages(serial: serial, userId: profile.userId)
    guard cloned.contains(pkg) else {
        fail("\(pkg) not visible to user \(profile.userId) after clone; saw \(cloned)")
    }
    pass("cloned \(pkg) into profile \(profile.userId) and verified visibility")

    if let stats = manager.getAppStorageStats(serial: serial, packageName: pkg, userId: profile.userId) {
        let data = stats.dataSize.map { "\($0)B" } ?? "n/a"
        pass("storage stats for \(pkg): apk=\(stats.apkSize)B data=\(data)")
        guard stats.apkSize > 0 else { fail("apkSize should be > 0") }
    } else {
        fail("getAppStorageStats returned nil for \(pkg)")
    }
} else {
    print("… no third-party app on the first profile; clone/storage steps skipped (fresh image)")
}

// 7. Erase the profile
guard manager.deleteUser(serial: serial, id: profile.userId),
      waitFor("profile removed", condition: { everyUser().count == 1 }) else {
    fail("profile \(profile.userId) still present after deletion")
}
pass("profile \(profile.userId) erased")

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
    cleanup()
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
cleanup()

print("\n✓ integration suite passed")
