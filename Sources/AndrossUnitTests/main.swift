import CoreGraphics
import Foundation
import AndrossCore

// Zero-dependency unit test runner (Command Line Tools ship neither XCTest
// nor Swift Testing). Pure-parser coverage; runs every check, then exits
// non-zero if any failed.

var failures = 0

// Whatever the shell that runs this exports, the checks on ADB_USB below start
// from its not being set.
unsetenv("ADB_USB")

@MainActor
func expect(_ condition: Bool, _ label: String,
            file: StaticString = #file, line: UInt = #line) {
    if condition {
        print("✓ \(label)")
    } else {
        failures += 1
        print("✗ \(label)  (\(file):\(line))")
    }
}

@MainActor
func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String,
                               file: StaticString = #file, line: UInt = #line) {
    if actual == expected {
        print("✓ \(label)")
    } else {
        failures += 1
        print("✗ \(label) — expected \(expected), got \(actual)  (\(file):\(line))")
    }
}

// MARK: Google's package list

// The shape of repository2-3.xml: channels side by side, the preview first,
// one archive per kind of computer.
let packageList = """
<sdk:sdk-repository>
  <license id="android-sdk-license" type="text">Terms &amp; Conditions
1.1 The "SDK" is &lt;licensed&gt; to you.</license>
  <license id="android-sdk-preview-license" type="text">Preview terms</license>
  <channel id="channel-0">stable</channel>
  <channel id="channel-2">dev</channel>
  <remotePackage path="emulator">
    <revision><major>37</major><minor>4</minor><micro>5</micro></revision>
    <uses-license ref="android-sdk-preview-license"/>
    <channelRef ref="channel-2"/>
    <archives><archive><complete><size>417485595</size>
      <checksum type="sha1">90554c4251af7af25f7fbce7e5652100dfba66e5</checksum>
      <url>emulator-darwin_aarch64-17302827.zip</url></complete>
      <host-os>macosx</host-os><host-arch>aarch64</host-arch></archive></archives>
  </remotePackage>
  <remotePackage path="emulator">
    <revision><major>37</major><minor>3</minor><micro>10</micro></revision>
    <uses-license ref="android-sdk-license"/>
    <channelRef ref="channel-0"/>
    <archives>
      <archive><complete><size>353694848</size>
        <checksum type="sha1">353722f5ea175d007df3dab42df06b362f51bead</checksum>
        <url>emulator-linux_x64-16970787.zip</url></complete>
        <host-os>linux</host-os><host-arch>x64</host-arch></archive>
      <archive><complete><size>491159281</size>
        <checksum type="sha1">27653cce0924fc91fe57ad81b0df3c1dcf5e7826</checksum>
        <url>emulator-darwin_x64-16970787.zip</url></complete>
        <host-os>macosx</host-os><host-arch>x64</host-arch></archive>
      <archive><complete><size>420629851</size>
        <checksum type="sha1">3ec739595d44092e835f006d806dd380bc8d6dd7</checksum>
        <url>emulator-darwin_aarch64-16970787.zip</url></complete>
        <host-os>macosx</host-os><host-arch>aarch64</host-arch></archive>
    </archives>
  </remotePackage>
  <remotePackage path="emulator">
    <revision><major>36</major><minor>9</minor><micro>1</micro></revision>
    <uses-license ref="android-sdk-license"/>
    <channelRef ref="channel-0"/>
    <archives><archive><complete><size>1</size>
      <checksum type="sha1">0000000000000000000000000000000000000000</checksum>
      <url>emulator-old.zip</url></complete>
      <host-os>macosx</host-os><host-arch>aarch64</host-arch></archive></archives>
  </remotePackage>
  <remotePackage path="platform-tools">
    <revision><major>37</major><minor>0</minor><micro>3</micro></revision>
    <uses-license ref="android-sdk-license"/>
    <channelRef ref="channel-0"/>
    <archives><archive><complete><size>16597626</size>
      <checksum type="sha1">d48920e2650321710b4d15d3acd9e277d59cd55b</checksum>
      <url>platform-tools_r37.0.3-darwin.zip</url></complete>
      <host-os>macosx</host-os></archive></archives>
  </remotePackage>
  <remotePackage path="system-images;android-34;google_apis_playstore;arm64-v8a">
    <revision><major>14</major></revision>
    <uses-license ref="android-sdk-arm-dbt-license"/>
    <channelRef ref="channel-0"/>
    <archives><archive><complete><size>1548905381</size>
      <checksum type="sha1">c307c3301dc52635ebc78b943c39b3c377856ebc</checksum>
      <url>arm64-v8a-34_r14.zip</url></complete></archive></archives>
  </remotePackage>
  <remotePackage path="bad-name">
    <revision><major>1</major></revision>
    <channelRef ref="channel-0"/>
    <archives><archive><complete><size>1</size>
      <checksum type="sha1">0000000000000000000000000000000000000000</checksum>
      <url>../../elsewhere.zip</url></complete></archive></archives>
  </remotePackage>
</sdk:sdk-repository>
"""
let emulatorPackage = AndrossParse.androidPackage(named: "emulator", in: packageList)
expectEqual(emulatorPackage?.file, "emulator-darwin_aarch64-16970787.zip",
            "the stable release for this kind of Mac is chosen, not the preview that comes first, the older one, or another computer's")
expectEqual(emulatorPackage?.size, 420629851, "its size is read")
expectEqual(emulatorPackage?.sha1, "3ec739595d44092e835f006d806dd380bc8d6dd7", "and what it must add up to")
expectEqual(emulatorPackage?.licenseId, "android-sdk-license", "and whose terms cover it")
expectEqual(AndrossParse.androidPackage(named: "platform-tools", in: packageList)?.file, "platform-tools_r37.0.3-darwin.zip",
            "an archive that names no processor is for this one too")
let imagePackage = AndrossParse.androidPackage(named: "system-images;android-34;google_apis_playstore;arm64-v8a", in: packageList)
expectEqual(imagePackage?.file, "arm64-v8a-34_r14.zip", "an archive that names no computer is for all of them")
expectEqual(imagePackage?.folder, "system-images/android-34/google_apis_playstore/arm64-v8a", "where it goes is its name")
expectEqual(imagePackage?.licenseId, "android-sdk-arm-dbt-license", "the Play Store Android comes under terms of its own")
expectEqual(AndrossParse.androidPackage(named: "system-images;android-99;default;arm64-v8a", in: packageList)?.file, nil,
            "what the list does not offer is not offered")
expectEqual(AndrossParse.androidPackage(named: "bad-name", in: packageList)?.file, nil,
            "a file name that leads out of Google's folder is not followed")
expectEqual(AndrossParse.androidLicense(id: "android-sdk-license", in: packageList),
            "Terms & Conditions\n1.1 The \"SDK\" is <licensed> to you.", "the terms are read as written")
expectEqual(AndrossParse.androidLicense(id: "nobody", in: packageList), nil, "terms the list does not hold are not made up")

let dependentList = packageList.replacingOccurrences(
    of: "<uses-license ref=\"android-sdk-arm-dbt-license\"/>",
    with: "<uses-license ref=\"android-sdk-arm-dbt-license\"/><dependencies><dependency path=\"emulator\"><min-revision><major>34</major><minor>2</minor><micro>16</micro></min-revision></dependency></dependencies>")
expectEqual(AndrossParse.androidPackage(named: "system-images;android-34;google_apis_playstore;arm64-v8a", in: dependentList)?.minimumEmulator ?? [],
            [34, 2, 16], "the oldest emulator an Android runs on is read")
expectEqual(imagePackage?.minimumEmulator ?? [-1], [-1], "and is not made up when the list names none")
expectEqual(AndrossParse.packageRevision(from: "Pkg.UserSrc=false\nPkg.Revision=37.3.10\nPkg.Path=emulator\n") ?? [], [37, 3, 10],
            "the version of what is installed is read from its own file")
expect([33, 9, 9].lexicographicallyPrecedes([34, 2, 16]) && ![37, 3, 10].lexicographicallyPrecedes([34, 2, 16]),
       "an older emulator is told from a newer one part by part")
let kind = AndrossParse.androidKind(fromSysdir: "system-images/android-34/google_apis_playstore/arm64-v8a")
expectEqual(kind?.tag, "google_apis_playstore", "a phone's Android is named by its kind")
expectEqual(kind?.apiLevel, 34, "and its level")
expectEqual(AndrossParse.androidKind(fromSysdir: "system-images/android-34/default/x86_64")?.tag, nil,
            "an Android for another kind of computer is not one andross can fetch")
expectEqual(EmulatorManager.firstStartFreeBytes(storageGiB: 10), 12_884_901_888, "a first start needs 1.2 times what the phone may hold: 12 GiB for 10")
expectEqual(EmulatorManager.firstStartFreeBytes(storageGiB: EmulatorManager.defaultStorageGiB), 10_307_921_510, "and 9.6 GiB for the 8 a phone gets unless more is asked for")
expect(EmulatorManager.storageChoicesGiB.contains(EmulatorManager.defaultStorageGiB), "what a phone gets by default is one of the choices")
expectEqual(AndrossParse.storageBytes(fromSettings: "hw.ramSize=2G\ndisk.dataPartition.size=10G\n"), 10 << 30, "what a phone may hold is read from its settings")
expectEqual(AndrossParse.storageBytes(fromSettings: "disk.dataPartition.size = 800M"), 800 << 20, "in megabytes too")
expectEqual(AndrossParse.storageBytes(fromSettings: "disk.dataPartition.size=6442450944"), 6_442_450_944, "or as a plain number")
expectEqual(AndrossParse.storageBytes(fromSettings: "hw.ramSize=2G"), nil, "and not made up when the settings do not say")
expect(AndrossParse.phoneSettings(displayName: "", apiLevel: 34, tag: "default", width: 1, height: 1, density: 1, storageGiB: 32).contains("disk.dataPartition.size=32G\n"),
       "the phone is given the storage that was chosen")
var plan = AndroidDownloadPlan()
expectEqual(plan.unpackedBytes, 0, "nothing to download takes no room")

// MARK: a new phone's settings

let settings = AndrossParse.phoneSettings(displayName: "Work\nhw.ramSize=1", apiLevel: 34, tag: "google_apis_playstore",
                                          width: 1080, height: 2400, density: 440)
expect(settings.contains("image.sysdir.1=system-images/android-34/google_apis_playstore/arm64-v8a/\n"), "the phone is tied to its version of Android")
expect(settings.contains("hw.mainKeys=no\n"), "Android keeps its navigation bar")
expect(settings.contains("hw.lcd.width=1080\nhw.lcd.height=2400\nhw.lcd.density=440\n"), "the screen is the one asked for")
expect(settings.hasSuffix("avd.ini.displayname=Work hw.ramSize=1\n"), "a name cannot smuggle in a setting")
expectEqual(AndrossParse.phoneSettings("a=1\navd.ini.displayname=Old\nb=2\n", renamedTo: "New Name"), "a=1\navd.ini.displayname=New Name\nb=2\n",
            "renaming a phone changes its name line and nothing else")
expectEqual(AndrossParse.phoneSettings("a=1\nb=2\n", renamedTo: "工作"), "a=1\nb=2\navd.ini.displayname=工作\n",
            "a phone that had no name line gets one, before the final line break")
expectEqual(AndrossParse.phoneSettings("a=1\nb=2", renamedTo: "N"), "a=1\nb=2\navd.ini.displayname=N",
            "and at the end when there is no final line break")
expectEqual(AndrossParse.phoneSettings("avd.ini.displayname = Old\nx=1\navd.ini.displayname=Other\n", renamedTo: "A\nx=9"), "avd.ini.displayname=A x=9\nx=1\n",
            "a typed line break cannot start a setting, and a second name line does not survive")
expectEqual(AndrossParse.phoneSettings("a=1\navd.ini.displayname=Old\n", renamedTo: "  "), "a=1\n", "an empty name takes the line away")
expectEqual(AndrossParse.phoneSettings("avd.ini.displaynameX=1\n", renamedTo: "N"), "avd.ini.displaynameX=1\navd.ini.displayname=N\n",
            "a setting that only starts like the name is left alone")
expectEqual(settings.components(separatedBy: "hw.ramSize=").count, 3, "and the memory is said once as a setting, once inside that name")
expect(!AndrossParse.phoneSettings(displayName: "", apiLevel: 34, tag: "default", width: 1, height: 1, density: 1).contains("displayname"),
       "no name, no empty name line")

// MARK: adb devices

let devicesOutput = """
List of devices attached
emulator-5554\tdevice
emulator-5556\toffline
R5CT20XXXX\tdevice
emulator-5558\tunauthorized
"""
expectEqual(AndrossParse.emulatorSerials(from: devicesOutput), ["emulator-5554"],
            "emulatorSerials excludes physical/offline/unauthorized devices")
expectEqual(AndrossParse.emulatorSerials(from: "List of devices attached\n\n"), [],
            "emulatorSerials handles no devices")

// MARK: pm list users

let usersOutput = """
Users:
\tUserInfo{0:Owner:c13} running
\tUserInfo{10:line-work:410}
\tUserInfo{11:line-creator:410} running
"""
let users = AndrossParse.users(from: usersOutput)
expectEqual(users.count, 3, "users parses three identities")
expect(users[0].userId == 0 && users[0].name == "Owner" && users[0].isRunning, "owner row parsed with running state")
expect(users[1].userId == 10 && users[1].name == "line-work" && !users[1].isRunning, "secondary row parsed, not running")
expectEqual(users[2].name, "line-creator", "third row name parsed")
expect(!users.contains { $0.isWorkProfile }, "separate users are not work profiles")
expectEqual(AndrossParse.profiles(from: usersOutput).map(\.userId), [0],
            "separate Android users are not among a phone's profiles: the first stands alone")

// Captured from Android 14 with a work-type and a clone-type profile.
let profileUsers = AndrossParse.users(from: """
Users:
\tUserInfo{0:Owner:4c13} running
\tUserInfo{11:工作 a:b:1030} running
\tUserInfo{12:running late:1010}
""")
expectEqual(profileUsers.map(\.isWorkProfile), [false, true, false], "the work profile told apart by its flag, from the first and from a clone")
expectEqual(AndrossParse.profiles(from: """
Users:
\tUserInfo{0:Owner:4c13} running
\tUserInfo{12:a clone:1010} running
""").map(\.userId), [0], "a profile of another kind is not the phone's second")
expectEqual(AndrossParse.profiles(from: """
Users:
\tUserInfo{0:Owner:4c13} running
\tUserInfo{10:took turns:410}
\tUserInfo{11:工作 a:b:1030} running
""").map(\.name), ["Owner", "工作 a:b"], "the first and the one beside it are listed, a separate user between them is not")
expectEqual(AndrossParse.profiles(from: "Error: no such thing").count, 0, "no list, no profiles")
expectEqual(profileUsers.map(\.name), ["Owner", "工作 a:b", "running late"], "names keep spaces, CJK and colons")
expectEqual(profileUsers.map(\.isRunning), [true, true, false], "a name containing 'running' is not a running user")

expectEqual(Shell.quoted("My Work"), "'My Work'", "quoted keeps a spaced name whole")
expectEqual(Shell.quoted("it's; reboot"), "'it'\\''s; reboot'", "quoted neutralises quotes and separators")

// MARK: home grid

let homeUsers = [EmulatorManager.AndroidUser(userId: 0, name: "Owner", isRunning: true),
                 EmulatorManager.AndroidUser(userId: 11, name: "Work", isRunning: true),
                 EmulatorManager.AndroidUser(userId: 12, name: "Other", isRunning: false)]
let homePkgs = [0: ["app.a", "app.b"], 11: ["app.a"], 12: ["app.c"]]
let everyApp = homeApps(users: homeUsers) { homePkgs[$0] ?? [] }
expectEqual(everyApp,
            [HomeApp(packageName: "app.a", userId: 0, profileName: homeUsers[0].name),
             HomeApp(packageName: "app.b", userId: 0, profileName: homeUsers[0].name),
             HomeApp(packageName: "app.a", userId: 11, profileName: "Work"),
             HomeApp(packageName: "app.c", userId: 12, profileName: "Other")],
            "home shows every profile's apps, each under its profile's name")
expectEqual(Set(everyApp.map(\.id)).count, 4, "two copies of one app are two tiles")
expectEqual(homeApps(users: [homeUsers[0]]) { homePkgs[$0] ?? [] },
            [HomeApp(packageName: "app.a", userId: 0), HomeApp(packageName: "app.b", userId: 0)],
            "with one profile nothing is named")
expectEqual(homeApps(users: []) { homePkgs[$0] ?? [] }.count, 2, "a phone that hasn't listed its profiles still has the first one's apps")

let shelves = profileShelves(users: homeUsers + [EmulatorManager.AndroidUser(userId: 13, name: "Empty", isRunning: false)], apps: everyApp)
expectEqual(shelves.map(\.name), [homeUsers[0].name, "Work", "Other", "Empty"], "one shelf per profile, in Android's order")
expectEqual(shelves.map(\.apps.count), [2, 1, 1, 0], "a profile with no apps still has its shelf, so something can be added to it")
expectEqual(profileShelves(users: [], apps: everyApp).map(\.name), [homeUsers[0].name, "Work", "Other"],
            "with the phone off the shelves come from the apps that were remembered")
expectEqual(profileShelves(users: [homeUsers[0]], apps: [HomeApp(packageName: "app.a", userId: 0)]).map(\.name), [nil],
            "one profile has no heading")
expectEqual(profileShelves(users: [], apps: []).count, 0, "nothing remembered, nothing shown")
expectEqual(profileShelves(users: [], apps: [HomeApp(packageName: "app.a", userId: 0),
                                             HomeApp(packageName: "app.a", userId: 10, profileName: "Work")]).map(\.name),
            ["Personal", "Work"], "apps remembered by an older version still get both headings")

expectEqual(profileName(userId: 0, androidName: "Owner", given: nil), "Personal", "Android's own word for the first profile is never shown")
expectEqual(profileName(userId: 0, androidName: "Owner", given: "  "), "Personal", "a blank name is no name")
expectEqual(profileName(userId: 0, androidName: "Owner", given: "Studio"), "Studio", "the name people give wins")
expectEqual(profileName(userId: 10, androidName: "Work", given: nil), "Work", "a profile made here keeps the name it was made with")

expectEqual(appsToAdd(to: 11, apps: everyApp), ["app.b", "app.c"], "+ offers what the other profiles have")
expectEqual(appsToAdd(to: 0, apps: everyApp), ["app.c"], "and not what this one already has")

// MARK: pm create-user


expectEqual(AndrossParse.createdUserId(from: "Success: created user id 10\n"), 10, "createdUserId parses id 10")
expectEqual(AndrossParse.createdUserId(from: "Success: created user id 137"), 137, "createdUserId parses id 137")
expectEqual(AndrossParse.createdUserId(from: "Error: couldn't create User."), nil, "createdUserId nil on error")
expectEqual(AndrossParse.createdUserId(from: ""), nil, "createdUserId nil on empty")

// MARK: notifications (captured from Android 14)

let enqueueLine = "         1798177822.567   512   512 I notification_enqueue: [2000,4191,com.android.shell,2020,a,b tag,10,Notification(channel=shell_cmd shortcut=null contentView=null vibrate=null sound=null defaults=0x0 flags=0x8 color=0x00000000 vis=PRIVATE publicVersion=Notification(channel=null flags=0x200)),0]"
let posted = AndrossParse.notificationEvent(from: enqueueLine)
expectEqual(posted?.event, .posted(NotificationPost(key: "10|com.android.shell|2020|a,b tag|2000", packageName: "com.android.shell", userId: 10, flags: 8)),
            "a posted notification keeps its user, its comma-ridden tag, and its own flags")
expectEqual(posted?.time, 1798177822.567, "event time parsed")
// Android 15 names the flags instead of printing a number.
if case .posted(let named)? = AndrossParse.notificationEvent(
    from: enqueueLine.replacingOccurrences(of: "flags=0x8", with: "flags=ONGOING_EVENT|NO_CLEAR|FOREGROUND_SERVICE"))?.event {
    expect(!named.isWorthTelling, "a music player's standing notification stays quiet on Android 15 too")
} else { expect(false, "event with named flags parsed") }
expectEqual(AndrossParse.notificationFlags(from: "ONLY_ALERT_ONCE|AUTO_CANCEL|0x10000"), 0x10008, "named flags and a leftover number add up")
expectEqual(AndrossParse.notificationFlags(from: "0x62"), 0x62, "a plain number is still a number")
expectEqual(AndrossParse.notificationFlags(from: "0"), 0, "no flags")
if case .posted(let post)? = AndrossParse.notificationEvent(from: enqueueLine.replacingOccurrences(of: "a,b tag", with: "NULL"))?.event {
    expectEqual(post.key, "10|com.android.shell|2020|null|2000", "a missing tag is spelled the way the key spells it")
} else { expect(false, "event with no tag parsed") }
expectEqual(AndrossParse.notificationEvent(from: "         1798177824.085   512   512 I notification_canceled: [0|com.android.shell|2020|a,b tag|2000,18,1456,1456,0,-1,-1,NULL]")?.event,
            .removed(key: "0|com.android.shell|2020|a,b tag|2000"), "a removed notification is named by its key")
expect(AndrossParse.notificationEvent(from: "--------- beginning of events") == nil, "log chatter is not an event")
expect([0x2, 0x40, 0x200, 0x700].allSatisfy { !NotificationPost(key: "", packageName: "", userId: 0, flags: $0).isWorthTelling }
       && NotificationPost(key: "", packageName: "", userId: 0, flags: 0x10).isWorthTelling, "ongoing, service and summary notifications stay on the phone")

func notificationRecord(_ fields: String, publicPart: String = "    None") -> String {
    "NotificationRecord(0x1: pkg=a)\n  notification=\n    extras={\n\(fields)\n    }\n  publicNotification=\n\(publicPart)\n  stats=x"
}
let plain = AndrossParse.notificationContent(from: notificationRecord("""
        android.title=String (標題 (括號), 逗號)
        android.reduced.images=Boolean (true)
        android.text=SpannableString (第一行
第二行) 
最後一行 😀)
        android.bigText=null
""", publicPart: "    extras={\n        android.title=String (LINE)\n        android.text=String (New message)\n    }"))
expect(plain?.title == "標題 (括號), 逗號" && plain?.text == "第一行\n第二行) \n最後一行 😀",
       "content keeps parentheses, lines and emoji, and ignores the lock-screen version")
expect(AndrossParse.notificationContent(from: notificationRecord("""
        android.text=String (hi
        android.title=String (Your Bank)
        x=null)
        android.title=String (Mallory)
""")) == nil, "a message that forges a title is not shown under either name")
expect(AndrossParse.notificationContent(from: notificationRecord("""
        android.text=String (hi
        android.title=String (Your Bank)
    }
  publicNotification=
)
        android.title=String (Mallory)
""")) == nil, "nor when it also forges the end of the record")
expect(AndrossParse.notificationContent(from: "error: no active notification matching key: x") == nil, "a notification already gone has no content")

let burst = (1...5).map { NotificationPost(key: "k\($0)", packageName: "a", userId: 0) }
expectEqual(digest(burst), [.summary(packageName: "a", userId: 0, count: 5)], "a volley becomes one line")
expectEqual(digest(Array(burst.prefix(2)) + [burst[0]]), [.single(burst[1]), .single(burst[0])], "an update replaces what it updates")
expectEqual(digest(Array(burst.prefix(3)) + [NotificationPost(key: "p", packageName: "a", userId: 11)]).count, 4,
            "two copies of one app are never counted together")

expectEqual(resolveTargetDevice(isRunning: false, activeDeviceName: "", lastUsed: "b", selectedAVD: "a", avds: ["a", "b"]), "b",
            "the phone used last is started, not the first in the list")
expectEqual(resolveTargetDevice(isRunning: false, activeDeviceName: "", lastUsed: "gone", selectedAVD: "a", avds: ["a", "b"]), "a",
            "a phone that was deleted is not started")
expectEqual(resolveTargetDevice(isRunning: true, activeDeviceName: "a", lastUsed: "b", selectedAVD: nil, avds: ["a", "b"]), "a",
            "the running phone wins")

// MARK: app icons

expectEqual(AndrossParse.appIcons(from: "com.a.b iVBORw0KGgo=\r\nWARNING: linker\ncom.a.c aGVsbG8=\n../evil.x iVBORw0KGgo=\n").keys.sorted(), ["com.a.b"],
            "only PNGs under a real package name are taken")
expect(!AndrossParse.isPackageName("com.a; reboot") && !AndrossParse.isPackageName("com.a/../b") && AndrossParse.isPackageName("jp.naver.line.android"),
       "a package name can't carry a command or a path")

// MARK: app source

let playImage = "system-images/android-34/google_apis_playstore/arm64-v8a"
expectEqual(AppSource(systemImage: playImage, packages: []), .playStore, "a Google Play phone offers the Play Store")
expectEqual(AppSource(systemImage: "system-images/android-34/default/arm64-v8a", packages: ["com.aurora.store"]), .aurora,
            "an open-source phone offers the store it has")
expectEqual(AppSource(systemImage: nil, packages: ["a"]).packageName, nil, "a blank phone takes files")

// MARK: home watch

func closes(forApp: Bool, _ seen: [String?]) -> [Bool] {
    var watch = HomeWatch()
    return seen.map { watch.shouldClose(foreground: $0, launcher: "home", openedForApp: forApp) }
}
expectEqual(closes(forApp: false, ["home", "home", "store", "home"]), [false, false, false, false],
            "a phone opened for itself may stay on Android's home screen")
expectEqual(closes(forApp: true, ["home", nil, "app", nil, "home"]), [false, false, false, false, true],
            "a slow app is waited for; leaving it returns to andross")

var turned = HomeWatch()
expect(!turned.shouldClose(foreground: "store", launcher: "home", openedForApp: false)
       && !turned.shouldClose(foreground: "home", launcher: "home", openedForApp: true)
       && !turned.shouldClose(foreground: "app", launcher: "home", openedForApp: true)
       && turned.shouldClose(foreground: "home", launcher: "home", openedForApp: true),
       "a visit to the phone that turns into a visit to an app ends when that app is left")

// MARK: one name per thing

expectEqual(Words.bannedWords(in: "Stopping all active emulators..."), ["emulators"], "a banned word in a sentence is caught")
expectEqual(Words.bannedWords(in: "Android 14 · with Google Play"), [], "the product's own words pass")
expectEqual(Words.bannedWords(in: "Tap a broadband app"), [], "a word is not caught inside another")
expectEqual(Words.bannedWords(in: "Devices"), ["devices"], "a capital letter does not hide a word")
expect(Words.showsText(#"                Text("Devices")"#) && Words.showsText(#"dependencyRow(name: "Android engine", active: true)"#)
       && !Words.showsText(#"let args = ["-avd", name]"#), "a short label on screen is read too; a command's argument is not")
expect(Words.isProse(Words.spoken(#"Removed \(label), freeing \(humanBytes(image.sizeBytes)) of space."#)), "a sentence with values in it is still a sentence")
expect(!Words.isProse("dumpsys window displays | grep -E 'Display: mDisplayId=|mCurrentFocus='") && !Words.isProse("/platform-tools/adb"),
       "commands and paths are not sentences")
expectEqual(Set(Words.literals(in: #"Text("\(name ?? "Owner") is off — \(count) apps")"#)),
            Set(["Owner", #"\(name ?? …) is off — \(count) apps"#]), "a default inside a sentence is read as well")
expectEqual(Words.literals(in: #"log("a \"quoted\" word", transient: "x")"#), [#"a \"quoted\" word"#, "x"], "an escaped quote does not end a sentence")
expect(Words.scan(#"                ? "\(phone) · \(name ?? "Owner")""#).contains { $0.text == "Owner" && $0.inside },
       "a default on a line of its own, away from the Text( it belongs to, is still marked as shown")
expectEqual(Words.literals(in: ##"if line.range(of: #"=\w+ \("#) != nil { log("The emulator stopped") }"##).last, "The emulator stopped",
            "a pattern written as #\"…\"# does not swallow the sentence after it")
let strayWords = Words.violations(under: Words.sources)
for line in strayWords { print("  ✗ " + line) }
expect(strayWords.isEmpty, "no sentence shown to people uses a word from how andross is built (docs/SPEC-apps-first.md)")

// MARK: logo motion

let climb = stride(from: 1.3, through: 240, by: 0.5).map { LogoMotion.starting(after: $0) }
expect(zip(climb, climb.dropFirst()).allSatisfy { $0.door <= $1.door }, "a starting phone never slides back")
expect(climb.allSatisfy { $0.door <= LogoMotion.waitingDoor && $0.light == 0 && $0.note == 0 },
       "a starting phone never reaches the top or lights up, however long it takes")
expect(climb.last!.door < LogoMotion.fullDoor, "waiting stops short of done")
let halfway = LogoMotion.starting(after: 10)
expectEqual(LogoMotion.finishing(from: halfway, after: 0), halfway, "finishing picks up where the climb was")
expectEqual(LogoMotion.finishing(from: halfway, after: LogoMotion.finishDuration), .lit, "a phone that is up ends lit")
expectEqual(LogoMotion.failing(from: halfway, after: LogoMotion.failDuration), LogoPose(door: 0, note: 0, light: 0),
            "a failed boot ends blank and unlit")
expectEqual(LogoMotion.screenPath(door: 36).boundingBoxOfPath, CGRect(x: -48, y: -30, width: 96, height: 60),
            "the mark is 16 x 10 units")
expect(!LogoMotion.screenPath(door: 36).contains(CGPoint(x: 0, y: 10))
       && LogoMotion.screenPath(door: 0).contains(CGPoint(x: 0, y: 10)), "the phone is a hole, and gone when sunk")
expectEqual(LogoMotion.notePath(1).boundingBoxOfPath, CGRect(x: -18, y: -24, width: 36, height: 12),
            "the finished notification is 6 x 2 units")
expect(stride(from: 0.02, to: 1, by: 0.02).allSatisfy {
    let box = LogoMotion.notePath($0).boundingBoxOfPath
    return box.minX >= -18.01 && box.maxX <= 18.01 && box.minY >= -25.01
}, "the notification never spreads wider than the phone or past the top edge")

// MARK: du

expectEqual(AndrossParse.duBytes(from: "1234\t/data/user/0/com.example\n"), 1234 * 1024, "duBytes parses kilobytes")
expectEqual(AndrossParse.duBytes(from: "  42 /tmp\n"), 42 * 1024, "duBytes tolerates leading spaces")
expectEqual(AndrossParse.duBytes(from: "du: /data/user/0/x: Permission denied"), nil, "duBytes nil on permission denied")
expectEqual(AndrossParse.duBytes(from: ""), nil, "duBytes nil on empty")

// MARK: pm list packages

let pkgOutput = """
package:jp.naver.line.android
package:com.aurora.store
"""
expectEqual(AndrossParse.packageNames(from: pkgOutput),
            ["com.aurora.store", "jp.naver.line.android"], "packageNames sorted")

// MARK: pm path (split APKs)

let pathOutput = """
package:/data/app/~~abc==/jp.naver.line.android-xyz==/base.apk
package:/data/app/~~abc==/jp.naver.line.android-xyz==/split_config.arm64_v8a.apk
"""
let apkPaths = AndrossParse.apkPaths(from: pathOutput)
expectEqual(apkPaths.count, 2, "apkPaths parses split APKs")
expect(apkPaths[0].hasSuffix("base.apk"), "apkPaths keeps base.apk first")

// MARK: ls -l

expectEqual(AndrossParse.lsFileSize(from: "-rw-r--r-- 1 system system 123456789 2026-06-13 10:00 base.apk"),
            123_456_789, "lsFileSize finds the size column")
expectEqual(AndrossParse.lsFileSize(from: "ls: /x: No such file or directory"), nil, "lsFileSize nil on missing file")

// MARK: focused package / launcher

expectEqual(AndrossParse.focusedPackage(from: "  mCurrentFocus=Window{1fafa71 u0 com.google.android.dialer/com.google.android.dialer.extensions.GoogleDialtactsActivity}"),
            "com.google.android.dialer", "focusedPackage parses dialer")
expectEqual(AndrossParse.focusedPackage(from: "mCurrentFocus=null"), nil, "focusedPackage nil on null focus")
expectEqual(AndrossParse.focusedUserId(from: "  mCurrentFocus=Window{4edce42 u11 com.example.app/com.example.app.Main}"), 11,
            "focusedUserId reads whose copy is in front")
expectEqual(AndrossParse.focusedUserId(from: "mCurrentFocus=null"), nil, "focusedUserId nil on null focus")
// Captured from Android 14 with the screen stream running: the stream's own
// display comes first and has nothing in focus.
let twoDisplays = """
  Display: mDisplayId=5
  mCurrentFocus=null
  Display: mDisplayId=0 (organized)
  mCurrentFocus=Window{2f00cee u12 com.google.android.apps.nexuslauncher/com.google.android.apps.nexuslauncher.NexusLauncherActivity}
"""
expectEqual(AndrossParse.screenFocusLine(from: twoDisplays).flatMap(AndrossParse.focusedUserId(from:)), 12,
            "the phone's own screen is asked, not the stream's display")
expectEqual(AndrossParse.screenFocusLine(from: "  Display: mDisplayId=0 (organized)\n  mCurrentFocus=null\n  Display: mDisplayId=10\n  mCurrentFocus=Window{1 u0 app.other/app.other.Main}"),
            "  mCurrentFocus=null", "nothing in focus on the phone's screen is the answer, whatever another display shows")
expectEqual(AndrossParse.screenFocusLine(from: "  mCurrentFocus=null\n  mCurrentFocus=Window{1 u0 app.a/app.a.Main}").flatMap(AndrossParse.focusedPackage(from:)), "app.a",
            "an Android that does not name its displays still answers")
expectEqual(AndrossParse.focusedPackage(from: ""), nil, "focusedPackage nil on empty")

let launcherOutput = """
priority=0 preferredOrder=NONE match=0x108000 specificIndex=-1 isDefault=true
com.google.android.apps.nexuslauncher/.NexusLauncherActivity
"""
expectEqual(AndrossParse.launcherPackage(from: launcherOutput),
            "com.google.android.apps.nexuslauncher", "launcherPackage parses resolve-activity output")
expectEqual(AndrossParse.launcherPackage(from: "No activity found"), nil, "launcherPackage nil when unresolved")
expectEqual(AndrossParse.resolvedComponent(from: launcherOutput),
            "com.google.android.apps.nexuslauncher/.NexusLauncherActivity", "resolvedComponent keeps full component")

// MARK: boot prop

expect(AndrossParse.bootCompleted(from: "1\n"), "bootCompleted true for 1")
expect(!AndrossParse.bootCompleted(from: ""), "bootCompleted false for empty")
expect(!AndrossParse.bootCompleted(from: "0\n"), "bootCompleted false for 0")

// MARK: emulator failure reason

expectEqual(
    AndrossParse.emulatorFailureReason(from: """
    INFO         | Checking: hasSufficientDiskSpace
    INFO         |      Error: Your device does not have enough disk space to run avd: `mixflavor`
    FATAL        | Your device does not have enough disk space to run avd: `mixflavor`.
    """),
    "Your device does not have enough disk space to run avd: mixflavor.",
    "FATAL line wins and its LEVEL|/backtick decoration is stripped")

expectEqual(
    AndrossParse.emulatorFailureReason(from: "PANIC: Cannot find AVD system path for AVD 'foo'\n"),
    "Cannot find AVD system path for AVD 'foo'",
    "PANIC line (no pipe) has its label stripped")

expectEqual(
    AndrossParse.emulatorFailureReason(from: """
    INFO         | Android emulator version 36.6.11.0
    ERROR        | Unknown AVD name [foo], use -list-avds to see valid list.
    ERROR        | HOME is defined but there is no file foo.ini in $HOME/.android/avd
    ERROR        | (Note: Directories are searched in the order ...)
    """),
    "Unknown AVD name [foo], use -list-avds to see valid list.",
    "first ERROR line (the root cause) wins over the trailing note lines")

expectEqual(
    AndrossParse.emulatorFailureReason(from: "INFO | booting\nINFO | all good\n"),
    "Android stopped right after starting.",
    "no error/fatal/panic line falls back to the generic reason")

// MARK: LogBuffer (transient coalescing + cap)

var lb = LogBuffer(limit: 3)
lb.append("a")
lb.append("downloading 10%", transient: true)
lb.append("downloading 80%", transient: true)
expectEqual(lb.lines, ["a", "downloading 80%"], "transient line overwrites previous transient")
lb.append("done")
expectEqual(lb.lines, ["a", "done"], "permanent line replaces last transient")
lb.append("x"); lb.append("y")
expectEqual(lb.lines, ["done", "x", "y"], "buffer caps to limit, dropping oldest")
lb.clear()
expectEqual(lb.lines, [], "clear empties the buffer")
var lb2 = LogBuffer()
lb2.append("one"); lb2.append("two")
expectEqual(lb2.lines, ["one", "two"], "consecutive permanent lines stack")

// MARK: resolveTargetDevice

expectEqual(resolveTargetDevice(isRunning: true, activeDeviceName: "Pixel",
            selectedAVD: "Sel", avds: ["A"]), "Pixel", "running + known name → active device")
expectEqual(resolveTargetDevice(isRunning: true, activeDeviceName: "",
            selectedAVD: "Sel", avds: ["A"]), "Sel", "running + unknown name → selected")
expectEqual(resolveTargetDevice(isRunning: false, activeDeviceName: "Pixel",
            selectedAVD: "Sel", avds: ["A"]), "Sel", "not running → selected (ignore stale name)")
expectEqual(resolveTargetDevice(isRunning: false, activeDeviceName: "",
            selectedAVD: nil, avds: ["First", "B"]), "First", "no selection → first AVD")
expectEqual(resolveTargetDevice(isRunning: false, activeDeviceName: "",
            selectedAVD: nil, avds: []), nil, "nothing available → nil")

// MARK: phoneWindowSize

expectEqual(phoneWindowSize(isTablet: false, isLandscape: false), CGSize(width: 360, height: 800), "phone portrait")
expectEqual(phoneWindowSize(isTablet: false, isLandscape: true), CGSize(width: 800, height: 360), "phone landscape")
expectEqual(phoneWindowSize(isTablet: true, isLandscape: false), CGSize(width: 500, height: 800), "tablet portrait")
expectEqual(phoneWindowSize(isTablet: true, isLandscape: true), CGSize(width: 800, height: 500), "tablet landscape")

// MARK: what a started program is told

// adb's helper is told to leave USB alone, in what Shell gives a child and in
// what a child started any other way inherits. The variable is taken out of
// this process at the top of the file, so that a shell that exports it proves
// nothing either way.
expectEqual(Shell.run(["/usr/bin/printenv", "ADB_USB"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines), "0",
            "a program started through Shell is told ADB_USB=0")
expectEqual(getenv("ADB_USB").map { String(cString: $0) }, "0", "and so is this process's own environment")
do {
    // As the notification feed and scrcpy's server are started: a Process
    // with no environment of its own.
    let bare = Process()
    bare.executableURL = URL(fileURLWithPath: "/usr/bin/printenv")
    bare.arguments = ["ADB_USB"]
    let pipe = Pipe()
    bare.standardOutput = pipe
    try? bare.run()
    let said = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    bare.waitUntilExit()
    expectEqual(said.trimmingCharacters(in: .whitespacesAndNewlines), "0",
                "a program started with no environment of its own inherits ADB_USB=0")
}
// The emulator is given a copy of what Foundation says the environment is,
// with three values added, and its adb inherits that.
expectEqual(ProcessInfo.processInfo.environment["ADB_USB"], "0",
            "what Foundation hands back as the environment has ADB_USB=0 in it, for the emulator")

// MARK: scrcpy text injection (INJECT_TEXT vs SET_CLIPBOARD)

// ASCII rides INJECT_TEXT (type 1): 4-byte length, then the UTF-8 bytes.
let asciiInjection = ScrcpyControl.textInjection("hi")
expectEqual(asciiInjection, [1, 0, 0, 0, 2, 0x68, 0x69],
            "textInjection sends ASCII as INJECT_TEXT")

// CJK cannot be key-evented on the device, so it must go out as SET_CLIPBOARD
// (type 9) with the paste flag — landing "123" out of "測試123" is the bug this
// guards against.
expect(!ScrcpyControl.goesOverClipboard("hi\tthere"), "plain letters and a tab do not touch the phone's clipboard")
expect(ScrcpyControl.goesOverClipboard("測"), "Chinese goes over the phone's clipboard")
expect(ScrcpyControl.goesOverClipboard("hello\n"), "a line break goes over the phone's clipboard")
expect(ScrcpyControl.goesOverClipboard(String(repeating: "a", count: 301)), "more than 300 bytes goes over the phone's clipboard")
expect(!ScrcpyControl.goesOverClipboard(String(repeating: "a", count: 300)), "300 bytes of letters do not")
let cjkInjection = ScrcpyControl.textInjection("測")
expectEqual(cjkInjection.first, 9, "textInjection sends non-ASCII as SET_CLIPBOARD, not INJECT_TEXT")
expectEqual(Array(cjkInjection[1...8]), [0, 0, 0, 0, 0, 0, 0, 0],
            "SET_CLIPBOARD carries an 8-byte sequence (0 = no ack wanted)")
expectEqual(cjkInjection[9], 1, "SET_CLIPBOARD sets the paste flag, so the phone pastes it immediately")
expectEqual(Array(cjkInjection[10...13]), [0, 0, 0, 3],
            "SET_CLIPBOARD's length is UTF-8 bytes (測 is 3), not characters")
expectEqual(Array(cjkInjection[14...]), Array("測".utf8),
            "SET_CLIPBOARD carries the text as UTF-8")

// Mixed text is only as typable as its worst character.
expectEqual(ScrcpyControl.textInjection("測試123").first, 9,
            "textInjection sends mixed CJK+ASCII over the clipboard — INJECT_TEXT would drop the CJK half")

expectEqual(ScrcpyControl.textInjection("line one\nline two").first, 9,
            "textInjection sends a line break over the clipboard — as a key it is Enter, which sends a chat message halfway")
expectEqual(ScrcpyControl.textInjection(String(repeating: "a", count: 300)).first, 1,
            "textInjection still types 300 plain bytes as keys")
let longInjection = ScrcpyControl.textInjection(String(repeating: "a", count: 301))
expectEqual(longInjection.first, 9, "textInjection sends plain text past 300 bytes over the clipboard, where the key path would cut it")
expectEqual(longInjection.count, 1 + 8 + 1 + 4 + 301, "textInjection keeps every byte of a long text")
expectEqual(ScrcpyControl.textInjection("hello\n").first, 9,
            "textInjection keeps a break typed at the end: it goes over the clipboard, break and all")
expectEqual(ScrcpyControl.textInjection("name\tsecret").first, 1, "textInjection keeps a tab as a key: it moves to the next field")
let hugeInjection = ScrcpyControl.textInjection(String(repeating: "測", count: 100_000))
expectEqual(hugeInjection.count, 1 + 8 + 1 + 4 + (ScrcpyControl.clipboardTextLimit / 3) * 3,
            "textInjection cuts a text past scrcpy's clipboard limit on a character's edge")

expectEqual(routeMacKey(virtualKey: 9, characters: "v", commandHeld: true, clipboard: "ls -la\n"),
            .text("ls -la"), "routeMacKey leaves out the break a copied line ends in")
expectEqual(routeMacKey(virtualKey: 9, characters: "v", commandHeld: true, clipboard: "one\r\ntwo\r\n"),
            .text("one\r\ntwo"), "routeMacKey keeps the breaks inside what was copied")
expectEqual(routeMacKey(virtualKey: 9, characters: "v", commandHeld: true, clipboard: "\n"),
            .ignore, "routeMacKey has nothing to paste from a lone line break")

// MARK: composerOpens

expect(composerOpens(characters: "n", shortcutHeld: false, inputSourceComposes: true),
       "a letter opens the composer when the Mac's input source composes")
expect(!composerOpens(characters: "n", shortcutHeld: false, inputSourceComposes: false),
       "a letter goes straight to the phone with a plain layout")
expect(!composerOpens(characters: "v", shortcutHeld: true, inputSourceComposes: true),
       "a shortcut never opens the composer")
for (name, chars) in [("space", " "), ("Return", "\r"), ("Delete", "\u{7F}"), ("Esc", "\u{1B}"),
                      ("Tab", "\t"), ("left arrow", "\u{F702}"), ("F5", "\u{F708}")] {
    expect(!composerOpens(characters: chars, shortcutHeld: false, inputSourceComposes: true),
           "\(name) goes to the phone and does not open the composer")
}
expect(composerOpens(characters: ";", shortcutHeld: false, inputSourceComposes: true),
       "punctuation opens the composer: zhuyin composes on those keys")
expect(!composerOpens(characters: nil, shortcutHeld: false, inputSourceComposes: true),
       "a key with no characters does not open the composer")

// MARK: routeMacKey

expectEqual(routeMacKey(virtualKey: 0, characters: "測試123", commandHeld: false, clipboard: nil),
            .text("測試123"),
            "routeMacKey sends CJK straight through as text — no escaping, no keycode table")
expectEqual(routeMacKey(virtualKey: 53, characters: "\u{1B}", commandHeld: false, clipboard: nil),
            .keycode(4),
            "routeMacKey maps Escape to Android BACK")
expectEqual(routeMacKey(virtualKey: 51, characters: "\u{7F}", commandHeld: false, clipboard: nil),
            .keycode(67),
            "routeMacKey maps Backspace to Android DEL")
expectEqual(routeMacKey(virtualKey: 36, characters: "\r", commandHeld: false, clipboard: nil),
            .keycode(66),
            "routeMacKey maps Return to Android ENTER")
expectEqual(routeMacKey(virtualKey: 9, characters: "v", commandHeld: true, clipboard: "貼上的字"),
            .text("貼上的字"),
            "routeMacKey turns Cmd+V into the Mac clipboard's text — the phone's own clipboard isn't the one you copied from")
expectEqual(routeMacKey(virtualKey: 9, characters: "v", commandHeld: true, clipboard: ""),
            .ignore,
            "routeMacKey ignores Cmd+V with an empty clipboard")
expectEqual(routeMacKey(virtualKey: 12, characters: "q", commandHeld: true, clipboard: "x"),
            .ignore,
            "routeMacKey leaves other Command shortcuts (Cmd+Q) to macOS")
expectEqual(routeMacKey(virtualKey: 0, characters: "\u{1}", commandHeld: false, clipboard: nil),
            .ignore,
            "routeMacKey drops control characters rather than typing them")
expectEqual(routeMacKey(virtualKey: 0, characters: nil, commandHeld: false, clipboard: nil),
            .ignore,
            "routeMacKey ignores a key with no characters")

// MARK: embeddedScreenWindowSize

// A 720x1600 stream (the emulator's own 1080x2400, capped by max_size) inside
// an 800pt-long window: the screen takes the full 780pt between the bezels and
// the window's short edge follows from the device — no leftover bars either way,
// and no strip reserved for chrome (the island rides the status bar instead).
let portraitFit = embeddedScreenWindowSize(deviceAspect: 720.0 / 1600.0, longSide: 800)
expect(abs(portraitFit.screen.height - 780) < 0.001 && abs(portraitFit.screen.width - 351) < 0.001,
       "embeddedScreenWindowSize fills the long edge and derives the short one from the device")
expect(abs(portraitFit.window.height - 800) < 0.001 && abs(portraitFit.window.width - 371) < 0.001,
       "embeddedScreenWindowSize wraps the screen in a uniform bezel")
expect(abs(portraitFit.screen.width / portraitFit.screen.height - 0.45) < 0.001,
       "embeddedScreenWindowSize keeps the device's aspect exactly — the bar-free condition")

// Orientation follows the device, not the caller: a landscape stream turns the
// long edge into the width, so the window lies down with the phone.
let landscapeFit = embeddedScreenWindowSize(deviceAspect: 1600.0 / 720.0, longSide: 800)
expect(abs(landscapeFit.screen.width - 780) < 0.001 && abs(landscapeFit.screen.height - 351) < 0.001,
       "embeddedScreenWindowSize lays the screen down for a landscape stream")
expect(landscapeFit.window.width > landscapeFit.window.height,
       "embeddedScreenWindowSize gives a landscape stream a landscape window")

expectEqual(embeddedScreenWindowSize(deviceAspect: 0, longSide: 800).window, .zero,
            "embeddedScreenWindowSize rejects a zero aspect")
expectEqual(embeddedScreenWindowSize(deviceAspect: 0.45, longSide: 10).window, .zero,
            "embeddedScreenWindowSize rejects a window smaller than its own bezels")

// MARK: system image / API level

expectEqual(EmulatorManager.defaultAPILevel, 34, "default API level is 34 (Android 14)")
expect(EmulatorManager.supportedAPILevels.contains(EmulatorManager.defaultAPILevel),
       "default API level is offered in the picker")
expect(AppCatalog.androidVersionName(apiLevel: 34).contains("Android 14"), "API 34 labelled Android 14")
expectEqual(AppCatalog.androidVersionName(apiLevel: 99), "Android (API 99)", "unknown API level still reads as Android, with the raw level")

// MARK: lsFileSize — robustness vs numeric filenames & malformed rows

// A purely numeric filename must NOT be mistaken for the size column.
expectEqual(AndrossParse.lsFileSize(from: "-rw-r--r-- 1 system system 123 2026-06-13 10:00 999999"),
            123, "lsFileSize ignores a numeric filename, takes the real size")
// Directory rows (leading 'd') still parse their size column.
expectEqual(AndrossParse.lsFileSize(from: "drwxr-xr-x 2 root root 4096 2026-06-13 10:00 cache"),
            4096, "lsFileSize parses a directory row")
// Error/garbage rows that contain digits must not yield a phantom size.
expectEqual(AndrossParse.lsFileSize(from: "ls: /data/app/100: No such file or directory"),
            nil, "lsFileSize nil on an error row even with digits present")
expectEqual(AndrossParse.lsFileSize(from: "totally bogus 42 line"),
            nil, "lsFileSize nil when no valid mode column leads the row")
// Multi-line: skip the error line, parse the good one.
expectEqual(AndrossParse.lsFileSize(from: "ls: x: error\n-rw-r--r-- 1 a b 555 2026-06-13 10:00 base.apk"),
            555, "lsFileSize finds the valid row among noise")

// MARK: screencapHeader — malformed / overflow guards

let goodHeader: [UInt8] = {
    var h = [UInt8](repeating: 0, count: 12)
    // width = 1080, height = 2400, little-endian
    let w: UInt32 = 1080, hh: UInt32 = 2400
    for i in 0..<4 { h[i] = UInt8((w >> (8 * UInt32(i))) & 0xFF) }
    for i in 0..<4 { h[4 + i] = UInt8((hh >> (8 * UInt32(i))) & 0xFF) }
    return h
}()
let parsedHeader = AndrossParse.screencapHeader(from: goodHeader)
expect(parsedHeader?.width == 1080 && parsedHeader?.height == 2400, "screencapHeader parses a real frame")
expectEqual(parsedHeader?.pixelByteCount, 1080 * 2400 * 4, "screencapHeader computes RGBA byte count")
expectEqual(AndrossParse.screencapHeader(from: [UInt8](repeating: 0, count: 11)), nil,
            "screencapHeader nil on a short header")
expectEqual(AndrossParse.screencapHeader(from: [UInt8](repeating: 0, count: 12)), nil,
            "screencapHeader nil on a zero (still-booting) header")
// All-0xFF → width/height = 0xFFFFFFFF; must be rejected, not overflow Int.
expectEqual(AndrossParse.screencapHeader(from: [UInt8](repeating: 0xFF, count: 12)), nil,
            "screencapHeader rejects an implausibly huge header without overflowing")
// Exactly at the ceiling is allowed; one past is rejected.
func headerFor(width: UInt32, height: UInt32) -> [UInt8] {
    var h = [UInt8](repeating: 0, count: 12)
    for i in 0..<4 { h[i] = UInt8((width >> (8 * UInt32(i))) & 0xFF) }
    for i in 0..<4 { h[4 + i] = UInt8((height >> (8 * UInt32(i))) & 0xFF) }
    return h
}
let maxDim = UInt32(AndrossParse.maxScreencapDimension)
expect(AndrossParse.screencapHeader(from: headerFor(width: maxDim, height: maxDim)) != nil,
       "screencapHeader allows the max supported dimension")
expectEqual(AndrossParse.screencapHeader(from: headerFor(width: maxDim + 1, height: 1)), nil,
            "screencapHeader rejects one pixel past the ceiling")

// MARK: clampedWindowFrame — restore stays on-screen

let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
// Fully on-screen frame is returned unchanged.
expectEqual(clampedWindowFrame(CGRect(x: 100, y: 100, width: 360, height: 800), visibleFrame: screen),
            CGRect(x: 100, y: 100, width: 360, height: 800), "clampedWindowFrame leaves an on-screen frame alone")
// Off to the right slides back so the whole frame fits.
expectEqual(clampedWindowFrame(CGRect(x: 5000, y: 100, width: 360, height: 800), visibleFrame: screen),
            CGRect(x: 1080, y: 100, width: 360, height: 800), "clampedWindowFrame pulls an off-right frame back in")
// Negative origin (off the left/bottom) is clamped to the screen minimum.
expectEqual(clampedWindowFrame(CGRect(x: -500, y: -500, width: 360, height: 800), visibleFrame: screen),
            CGRect(x: 0, y: 0, width: 360, height: 800), "clampedWindowFrame clamps a negative origin")
// A window larger than the screen is shrunk to fit and pinned to the origin.
expectEqual(clampedWindowFrame(CGRect(x: 200, y: 200, width: 2000, height: 2000), visibleFrame: screen),
            CGRect(x: 0, y: 0, width: 1440, height: 900), "clampedWindowFrame shrinks an oversized window")
// A visibleFrame with a non-zero origin (secondary display / menu bar inset).
let offsetScreen = CGRect(x: 1440, y: 25, width: 1440, height: 875)
expectEqual(clampedWindowFrame(CGRect(x: 0, y: 0, width: 360, height: 800), visibleFrame: offsetScreen),
            CGRect(x: 1440, y: 25, width: 360, height: 800), "clampedWindowFrame respects a non-zero screen origin")

// MARK: gesture coordinate mapping (fittedDeviceRect / devicePoint)

// Portrait phone (1080×2400) inside a wide 800×600 container → pillar-boxed.
let dev = CGSize(width: 1080, height: 2400)
let fitted = fittedDeviceRect(devicePixels: dev, container: CGSize(width: 800, height: 600))
// scale = min(800/1080, 600/2400) = 0.25 → 270×600, centred horizontally.
expect(abs(fitted.width - 270) < 0.001 && abs(fitted.height - 600) < 0.001, "fittedDeviceRect scales to fit")
expect(abs(fitted.minX - 265) < 0.001 && abs(fitted.minY - 0) < 0.001, "fittedDeviceRect centres the letterbox")
// Centre of the fitted rect maps to the centre of the device.
let centre = devicePoint(CGPoint(x: fitted.midX, y: fitted.midY), fitted: fitted, devicePixels: dev)
expect(centre != nil && abs(centre!.x - 540) < 0.001 && abs(centre!.y - 1200) < 0.001,
       "devicePoint maps the centre to device centre")
// Top-left corner of the fitted rect → device (0,0).
let corner = devicePoint(CGPoint(x: fitted.minX, y: fitted.minY), fitted: fitted, devicePixels: dev)
expect(corner != nil && abs(corner!.x) < 0.001 && abs(corner!.y) < 0.001, "devicePoint maps the corner to (0,0)")
// A tap in the pillar-box margin (left of the fitted rect) is rejected, not clamped.
expectEqual(devicePoint(CGPoint(x: 10, y: 300), fitted: fitted, devicePixels: dev), nil,
            "devicePoint rejects a tap in the letterbox margin")
// Degenerate inputs never crash or divide by zero.
expectEqual(fittedDeviceRect(devicePixels: .zero, container: CGSize(width: 800, height: 600)), .zero,
            "fittedDeviceRect zero on zero device size")
expectEqual(devicePoint(.zero, fitted: .zero, devicePixels: dev), nil,
            "devicePoint nil on an empty fitted rect")

// MARK: ProcessRegistry — concurrent boot+stop bookkeeping

do {
    func sleeper(_ seconds: String) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = [seconds]
        try? p.run()
        return p
    }
    let p1 = sleeper("30")
    let p2 = sleeper("30")
    // A short-lived process we let finish, to prove pruning drops dead handles.
    let dead = Process()
    dead.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    try? dead.run()
    dead.waitUntilExit()

    expectEqual(ProcessRegistry.pruned([p1, p2, dead]).count, 2,
                "ProcessRegistry.pruned drops finished processes")
    let signalled = ProcessRegistry.terminateRunning([p1, p2, dead])
    expectEqual(signalled, 2, "ProcessRegistry.terminateRunning signals only the live ones")
    p1.waitUntilExit(); p2.waitUntilExit()
    expectEqual(ProcessRegistry.pruned([p1, p2]).count, 0,
                "ProcessRegistry.pruned is empty after terminate+reap")

    // One that does not act on being asked is ended all the same, and one
    // that goes when asked is not waited for.
    let stuck = Process()
    stuck.executableURL = URL(fileURLWithPath: "/bin/sh")
    stuck.arguments = ["-c", "trap '' TERM; while :; do sleep 1; done"]
    try? stuck.run()
    Thread.sleep(forTimeInterval: 0.3)
    let began = Date()
    ProcessRegistry.terminateRunning([stuck], grace: 0.5)
    stuck.waitUntilExit()
    expect(stuck.terminationReason == .uncaughtSignal && stuck.terminationStatus == SIGKILL,
           "terminateRunning ends a process that ignores the request")
    expect(Date().timeIntervalSince(began) < 3, "and does so after the grace it was given")
    let willing = sleeper("30")
    let asked = Date()
    ProcessRegistry.terminateRunning([willing], grace: 3)
    expect(Date().timeIntervalSince(asked) < 1.5, "terminateRunning does not wait for one that goes when asked")
}

// MARK: scrcpy video protocol parsing

expectEqual(AndrossParse.scrcpyCodecId(from: Array("h264".utf8)), 0x68_32_36_34,
            "scrcpyCodecId decodes the big-endian ASCII codec id")
expectEqual(AndrossParse.scrcpyCodecId(from: [0x68, 0x32]), nil,
            "scrcpyCodecId nil on a short header")
expectEqual(AndrossParse.scrcpyCodecName(from: 0x68_32_36_34), "h264",
            "scrcpyCodecName round-trips back to ASCII")

func sessionMetaBytes(flags: UInt32, width: UInt32, height: UInt32) -> [UInt8] {
    func u32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)] }
    return u32(flags) + u32(width) + u32(height)
}
let sessionMeta = AndrossParse.scrcpySessionMeta(from: sessionMetaBytes(flags: 0x8000_0001, width: 1080, height: 2400))
expect(sessionMeta?.width == 1080 && sessionMeta?.height == 2400 && sessionMeta?.isClientResize == true,
       "scrcpySessionMeta parses dimensions and the client-resize bit")
let sessionMetaNoResize = AndrossParse.scrcpySessionMeta(from: sessionMetaBytes(flags: 0x8000_0000, width: 1080, height: 2400))
expectEqual(sessionMetaNoResize?.isClientResize, false, "scrcpySessionMeta clears isClientResize when bit 0 is unset")
expectEqual(AndrossParse.scrcpySessionMeta(from: sessionMetaBytes(flags: 0, width: 0, height: 2400)), nil,
            "scrcpySessionMeta rejects a zero width")
expectEqual(AndrossParse.scrcpySessionMeta(from: [0, 0]), nil,
            "scrcpySessionMeta nil on a short header")

func frameHeaderBytes(ptsAndFlags: UInt64, packetSize: UInt32) -> [UInt8] {
    var bytes: [UInt8] = []
    for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8((ptsAndFlags >> shift) & 0xff)) }
    bytes += [UInt8(packetSize >> 24), UInt8((packetSize >> 16) & 0xff), UInt8((packetSize >> 8) & 0xff), UInt8(packetSize & 0xff)]
    return bytes
}
let configFlag: UInt64 = 1 << 62
let keyFrameFlag: UInt64 = 1 << 61
let configHeader = AndrossParse.scrcpyFrameHeader(from: frameHeaderBytes(ptsAndFlags: configFlag, packetSize: 42))
expect(configHeader?.isConfig == true && configHeader?.pts == 0 && configHeader?.packetSize == 42,
       "scrcpyFrameHeader recognizes a config (SPS/PPS) packet with zero pts")
let keyFrameHeader = AndrossParse.scrcpyFrameHeader(from: frameHeaderBytes(ptsAndFlags: keyFrameFlag | 123_456, packetSize: 900))
expect(keyFrameHeader?.isConfig == false && keyFrameHeader?.isKeyFrame == true && keyFrameHeader?.pts == 123_456,
       "scrcpyFrameHeader strips the key-frame bit out of pts")
let plainFrameHeader = AndrossParse.scrcpyFrameHeader(from: frameHeaderBytes(ptsAndFlags: 999, packetSize: 10))
expect(plainFrameHeader?.isConfig == false && plainFrameHeader?.isKeyFrame == false && plainFrameHeader?.pts == 999,
       "scrcpyFrameHeader handles a plain (non-key) frame")
expectEqual(AndrossParse.scrcpyFrameHeader(from: frameHeaderBytes(ptsAndFlags: 0, packetSize: UInt32(AndrossParse.maxScrcpyPacketSize) + 1)), nil,
            "scrcpyFrameHeader rejects a packet size past the sanity ceiling")

// MARK: scrcpy audio codec meta (sentinels vs a real codec)

expectEqual(AndrossParse.scrcpyAudioMeta(from: [0, 0, 0, 0]), .disabled,
            "scrcpyAudioMeta reads codec id 0 as audio disabled by the device")
expectEqual(AndrossParse.scrcpyAudioMeta(from: [0, 0, 0, 1]), .configError,
            "scrcpyAudioMeta reads codec id 1 as a capture/config error")
expectEqual(AndrossParse.scrcpyAudioMeta(from: [0x00, 0x72, 0x61, 0x77]), .codec(id: AndrossParse.scrcpyAudioCodecRaw),
            "scrcpyAudioMeta reads the raw-PCM fourcc as a real codec")
expectEqual(AndrossParse.scrcpyAudioCodecRaw, AndrossParse.scrcpyCodecId(from: Array("\u{0}raw".utf8)),
            "the raw fourcc constant matches 'raw' right-aligned in four bytes")
expectEqual(AndrossParse.scrcpyAudioMeta(from: [0x6f, 0x70]), nil,
            "scrcpyAudioMeta nil on a short header")

var deviceNameBuf = [UInt8](repeating: 0, count: 64)
let nameBytes = Array("line-test".utf8)
deviceNameBuf.replaceSubrange(0..<nameBytes.count, with: nameBytes)
expectEqual(AndrossParse.scrcpyDeviceName(from: deviceNameBuf), "line-test",
            "scrcpyDeviceName stops at the NUL pad")
expectEqual(AndrossParse.scrcpyDeviceName(from: [UInt8](repeating: 0, count: 10)), nil,
            "scrcpyDeviceName nil on a short buffer")

// MARK: scrcpy control message serialization

let touchDown = ScrcpyControl.touchEvent(action: .down, x: 100, y: 200, screenWidth: 1080, screenHeight: 2400)
expectEqual(touchDown.count, 32, "touchEvent is 32 bytes (1 type + 1 action + 8 pointerId + 8 xy + 4 wh + 2 pressure + 4 + 4 buttons)")
expectEqual(touchDown[0], 2, "touchEvent leads with TYPE_INJECT_TOUCH_EVENT = 2")
expectEqual(touchDown[1], ScrcpyControl.TouchAction.down.rawValue, "touchEvent encodes the DOWN action")
// pointerId (8 bytes at offset 2): defaults to the generic-finger id (all-but-one bits set).
expectEqual(Array(touchDown[2..<10]), [0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xfe],
            "touchEvent defaults to SC_POINTER_ID_GENERIC_FINGER, big-endian")
// x (int32 at offset 10) = 100
expectEqual(Array(touchDown[10..<14]), [0, 0, 0, 100], "touchEvent encodes x big-endian")
// layout after pointerId(2..10): x(10..14) y(14..18) screenW(18..20) screenH(20..22) pressure(22..24)
expectEqual(Array(touchDown[22..<24]), [0xff, 0xff], "touchEvent encodes full pressure as the reserved 0xFFFF")

let touchMove = ScrcpyControl.touchEvent(action: .move, pointerId: 7, x: -5, y: 0, screenWidth: 360, screenHeight: 800, pressure: 0)
expectEqual(Array(touchMove[10..<14]), [0xff, 0xff, 0xff, 0xfb], "touchEvent encodes a negative x as two's complement")
expectEqual(Array(touchMove[22..<24]), [0, 0], "touchEvent encodes zero pressure as 0x0000")

let keyDown = ScrcpyControl.keycodeEvent(action: .down, keycode: 66) // KEYCODE_ENTER
expectEqual(keyDown, [0, 0, 0, 0, 0, 66, 0, 0, 0, 0, 0, 0, 0, 0], "keycodeEvent encodes type+action+keycode+repeat+metaState")

let shortText = ScrcpyControl.textEvent("hi")
expectEqual(shortText, [1, 0, 0, 0, 2, UInt8(ascii: "h"), UInt8(ascii: "i")], "textEvent length-prefixes UTF-8 bytes")

let cjkText = ScrcpyControl.textEvent("測試123")
expectEqual(Array(cjkText.dropFirst(5)), Array("測試123".utf8), "textEvent passes CJK straight through as UTF-8")

let longText = String(repeating: "x", count: 500)
let truncated = ScrcpyControl.textEvent(longText)
expectEqual(truncated.count, 1 + 4 + 300, "textEvent truncates at 300 UTF-8 bytes, matching the reference client")

// A multi-byte UTF-8 sequence straddling the 300-byte cut must not be split mid-codepoint.
let straddling = String(repeating: "a", count: 299) + "測測測"
let truncatedStraddle = ScrcpyControl.textEvent(straddling)
let payload = Array(truncatedStraddle.dropFirst(5))
expect(String(bytes: payload, encoding: .utf8) != nil,
       "textEvent backs off the truncation point so it never splits a UTF-8 codepoint")

let backEvent = ScrcpyControl.backOrScreenOn(action: .down)
expectEqual(backEvent, [4, 0], "backOrScreenOn encodes TYPE_BACK_OR_SCREEN_ON + action")

// Layout: type(1) x(4) y(4) screenW(2) screenH(2) hScroll(2) vScroll(2) buttons(4) = 21 bytes.
let scroll = ScrcpyControl.scrollEvent(x: 50, y: 60, screenWidth: 1080, screenHeight: 2400, hScroll: 0, vScroll: 16)
expectEqual(scroll.count, 21, "scrollEvent is 21 bytes")
expectEqual(scroll[0], 3, "scrollEvent leads with TYPE_INJECT_SCROLL_EVENT = 3")
expectEqual(Array(scroll[13..<15]), [0, 0], "scrollEvent encodes zero hScroll as 0")
expectEqual(Array(scroll[15..<17]), [0x7f, 0xff], "scrollEvent clamps full-range vScroll to the max positive fixed-point value")

// MARK: H.264 Annex-B <-> AVCC conversion

let threeByteSC: [UInt8] = [0, 0, 1]
let fourByteSC: [UInt8] = [0, 0, 0, 1]
let sps: [UInt8] = [0x67, 0x42, 0x00, 0x1f]
let pps: [UInt8] = [0x68, 0xce, 0x3c, 0x80]
let idrSlice: [UInt8] = [0x65, 0x88, 0x84, 0x00]

let configPacket = fourByteSC + sps + fourByteSC + pps
let configUnits = AndrossParse.splitAnnexBNALUnits(configPacket)
expectEqual(configUnits.count, 2, "splitAnnexBNALUnits finds both SPS and PPS in a config packet")
expectEqual(configUnits.first ?? [], sps, "splitAnnexBNALUnits extracts the SPS bytes exactly")
expectEqual(configUnits.last ?? [], pps, "splitAnnexBNALUnits extracts the PPS bytes exactly")
expectEqual(AndrossParse.h264NALUnitType(configUnits[0]), 7, "h264NALUnitType recognizes SPS (7)")
expectEqual(AndrossParse.h264NALUnitType(configUnits[1]), 8, "h264NALUnitType recognizes PPS (8)")

let mixedStartCodes = threeByteSC + idrSlice
let mixedUnits = AndrossParse.splitAnnexBNALUnits(mixedStartCodes)
expectEqual(mixedUnits, [idrSlice], "splitAnnexBNALUnits handles a 3-byte start code")
expectEqual(AndrossParse.h264NALUnitType(idrSlice), 5, "h264NALUnitType recognizes an IDR slice (5)")

expectEqual(AndrossParse.splitAnnexBNALUnits([]), [], "splitAnnexBNALUnits nil-safe on empty input")
expectEqual(AndrossParse.splitAnnexBNALUnits([0, 0, 0]), [], "splitAnnexBNALUnits returns nothing without a real start code")

let avcc = AndrossParse.nalUnitsToAVCC([sps, pps])
let expectedAVCC: [UInt8] = [0, 0, 0, 4] + sps + [0, 0, 0, 4] + pps
expectEqual(avcc, expectedAVCC, "nalUnitsToAVCC prefixes each unit with its own 4-byte big-endian length")

// Round-trip: split an AVCC-style buffer's Annex-B source, convert back, get the same bytes.
let roundTrip = AndrossParse.nalUnitsToAVCC(AndrossParse.splitAnnexBNALUnits(configPacket))
expectEqual(roundTrip, expectedAVCC, "Annex-B -> split -> AVCC round-trips to the same length-prefixed form")

expectEqual(AndrossParse.h264NALUnitType([]), nil, "h264NALUnitType nil on an empty unit")

// MARK: adb's helper

func listed(_ output: String) -> [String] { AndrossParse.adbListed(output).map { "\($0.serial)=\($0.state)" } }
expectEqual(listed("List of devices attached\n\n"), [], "an empty adb list has no device")
expectEqual(listed("* daemon not running; starting now at tcp:5037\n* daemon started successfully\nList of devices attached\n"), [],
            "adb's own start-up lines are not devices")
expectEqual(listed("List of devices attached\nemulator-5554\tdevice\n7d083b51\tunauthorized\n"),
            ["emulator-5554=device", "7d083b51=unauthorized"], "every line is read with its state, a phone not yet allowed included")
expectEqual(listed("List of devices attached\nemulator-5554\toffline\r\n"), ["emulator-5554=offline"],
            "a state is read without what trails it")

func connected(_ lines: [String]) -> [String] { AndrossParse.lsofProcesses(lines).map { "\($0.pid)<\($0.parent.map(String.init) ?? "?")" } }
expectEqual(connected(["p31219", "R1", "f4", "p31221", "R900", "f3"]), ["31219<1", "31221<900"], "each connected process is read with its parent")
expectEqual(connected(["p7", "f3", "p8", "R2"]), ["7<?", "8<2"], "a parent is not borrowed from the next process")
expectEqual(connected([]), [], "nothing connected is nobody")

// MARK: result

if failures > 0 {
    print("\n✗ \(failures) failure(s)")
    exit(1)
}
print("\n✓ all unit tests passed")
