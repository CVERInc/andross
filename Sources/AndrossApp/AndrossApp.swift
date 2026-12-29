import SwiftUI
import AppKit
import AndrossCore
import UniformTypeIdentifiers
import ServiceManagement
import Signet

// The android-green / slate palette and Color(hex:) now come from Signet
// (the shared design system); andross's values live there as AndrossTheme.

extension View {
    func liquidGlassBackground(cornerRadius: CGFloat = 8, customBorderColor: Color? = nil) -> some View {
        self
            .background(Color.white.opacity(0.05))
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        customBorderColor ?? Color.white.opacity(0.12),
                        lineWidth: 1
                    )
            )
    }
}

extension View {
    /// What a group of rows sits on, as on an iPhone: flat, a shade lighter
    /// than what is behind it, with no edge drawn.
    func groupedPanel() -> some View {
        self
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Receives .apk files opened from Finder (double-click / drag onto the
/// app icon) — the thin Android just runs whatever you hand it.
final class AndrossAppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.pathExtension.lowercased() == "apk" {
            Task { @MainActor in
                AppModel.shared.handleIncomingAPK(url)
            }
        }
    }

    // Some launch paths still deliver documents through the legacy API.
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        guard url.pathExtension.lowercased() == "apk" else { return false }
        Task { @MainActor in
            AppModel.shared.handleIncomingAPK(url)
        }
        return true
    }

    // Quitting andross shouldn't leave a booted emulator running as an
    // orphan process — stop everything first, then let the app finish
    // quitting. stopAll() shells out to adb, so it's kept off the main
    // thread and the app waits for it via .terminateLater.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppModel.shared
        let androidOn = model.activeSerial != nil || model.boot != nil
        // A quit the Mac asked for, to log out, restart or shut down, is not
        // one to hold up with a question; the explanation keeps for a quit
        // somebody chose.
        let bySystem = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: kAEQuitReason) != nil
        // Said once: after that, quitting is known to mean this.
        if androidOn, !bySystem, !UserDefaults.standard.bool(forKey: "saidQuitTurnsAndroidOff") {
            UserDefaults.standard.set(true, forKey: "saidQuitTurnsAndroidOff")
            let alert = NSAlert()
            alert.messageText = "Quitting turns Android off"
            alert.informativeText = "Notifications from your apps stop until andross is opened again. To keep them coming, close the window instead: Android stays on behind it."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Close Window")
            if alert.runModal() != .alertFirstButtonReturn {
                model.hideWindow()
                return .terminateCancel
            }
        }
        // From here nothing gets started, a start on open included.
        model.quitting = true
        // Nor asked after: the feed would otherwise go on trying to reach a
        // phone that is being turned off, through adb.
        NotificationRelay.shared.follow(nil)
        // Android shuts down properly, which takes a few seconds.
        if androidOn { model.showTurningOff() }
        DispatchQueue.global(qos: .userInitiated).async {
            _ = EmulatorManager.shared.stopAll()
            EmulatorManager.shared.stopAdbHelperIfOurs()
            // Through the run loop, not the main queue: while andross waits
            // to quit the queue is not served if the quit itself was asked
            // for from a job on it, and the answer would never arrive.
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                MainActor.assumeIsolated { NSApp.reply(toApplicationShouldTerminate: true) }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        return .terminateLater
    }

    // Closing the window puts it away; the phone stays on and keeps notifying.
    // Only Quit turns it off (applicationShouldTerminate above).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        AppModel.shared.showWindow()
        return false
    }
}

// A launcher rather than `@main` on the App itself, so a question can be answered before SwiftUI
// takes the process over: the build script asks the installed binary whether it can find its own
// resources, and must get an exit code back, not a window (see ScrcpyClient.verifyResources).
@main
enum AndrossLauncher {
    static func main() {
        if CommandLine.arguments.contains("--verify-resources") {
            exit(ScrcpyClient.verifyResources())
        }
        AndrossApp.main()
    }
}

struct AndrossApp: App {
    @NSApplicationDelegateAdaptor(AndrossAppDelegate.self) var delegate

    var body: some Scene {
        WindowGroup("andross") {
            ContentView()
                .preferredColorScheme(.dark)
                .tint(.androidGreen)
                .cverTheme(AndrossTheme())
                .background(Color.clear)
                // SwiftUI lifecycle delivers Finder-opened documents here,
                // not to the app delegate's open-urls callback.
                .onOpenURL { url in
                    if url.pathExtension.lowercased() == "apk" {
                        AppModel.shared.handleIncomingAPK(url)
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            // One window, one phone: no New Window, and Close puts it away.
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .saveItem) {
                Button("Close Window") { AppModel.shared.hideWindow() }
                    .keyboardShortcut("w")
            }
            // Where a Mac app keeps its settings: its own menu, and ⌘,.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { AppModel.shared.openSettings() }
                    .keyboardShortcut(",")
            }
            // View: the window's sizes, where a Mac keeps them. What SwiftUI
            // puts there by itself, a sidebar and a toolbar to show or
            // hide, andross does not have.
            CommandGroup(replacing: .sidebar) {
                Button("Phone (Portrait)") { AppModel.shared.setWindowSize(tablet: false, landscape: false) }
                Button("Phone (Landscape)") { AppModel.shared.setWindowSize(tablet: false, landscape: true) }
                Button("Tablet (Portrait)") { AppModel.shared.setWindowSize(tablet: true, landscape: false) }
                Button("Tablet (Landscape)") { AppModel.shared.setWindowSize(tablet: true, landscape: true) }
            }
            CommandGroup(replacing: .toolbar) {}
            // Window: the system's Minimize asks the window's yellow button,
            // and this window has none of the system's (measured: ⌘M did
            // nothing). So it does what andross's own yellow light does.
            // Zoom goes: the window's sizes are in View.
            CommandGroup(replacing: .windowSize) {
                Button("Minimize") { AppModel.shared.mainWindow?.miniaturize(nil) }
                    .keyboardShortcut("m")
            }
            // Help that opens something: by default the item is there and
            // answers that there is no help.
            CommandGroup(replacing: .help) {
                Button("andross Help") {
                    if let page = URL(string: "https://github.com/CVERInc/andross#readme") { NSWorkspace.shared.open(page) }
                }
                .keyboardShortcut("?")
            }
        }
    }
}

/// Human byte size, but an em dash for zero — ByteCountFormatter renders 0 as
/// the literal "Zero KB", which in a storage row reads like a failure, not
/// "nothing here".
func humanBytes(_ bytes: Int64) -> String {
    bytes <= 0 ? "—" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

/// avdmanager rejects any AVD name outside [a-zA-Z0-9._-] ("contains invalid
/// characters"), so a typed space or CJK name silently fails to create.
/// Clean whatever the user types live — spaces become hyphens, other stray
/// characters are dropped — so the name in the field always builds.
func sanitizeAVDName(_ raw: String) -> String {
    var out = ""
    for ch in raw {
        if ch == " " {
            out.append("-")
        } else if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "." || ch == "_" || ch == "-") {
            out.append(ch)
        }
    }
    return out
}

// GUI State Control Model
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var avds: [String] = []
    /// AVD id → the name to show for it. Operations use the id in `avds`;
    /// every visible surface resolves through here via `displayName(for:)`.
    @Published var avdDisplayNames: [String: String] = [:]
    @Published var selectedAVD: String?
    /// Installed Android system images (Settings), and the sysdir prefixes
    /// currently in use by an AVD so those can't be reclaimed out from under a
    /// phone.
    @Published var systemImages: [InstalledImage] = []
    @Published var imagesInUse: Set<String> = []
    @Published var systemImageOfPhone: [String: String] = [:]
    @Published var logs: [String] = []
    @Published var isCreating = false
    @Published var progressMessage = ""
    /// What is happening right now under `progressMessage`, in a sentence.
    @Published var progressDetail = ""
    /// How far a download has come, 0 to 1; nil when nothing is being counted.
    @Published var progressFraction: Double?
    @Published var isDragging = false
    
    // Identity (Tank) Management State
    @Published var identities: [EmulatorManager.AndroidUser] = []
    @Published var activeDeviceName = "" {
        // A phone started outside andross is still the one in use.
        didSet { if !activeDeviceName.isEmpty, boot == nil { lastPhone = activeDeviceName } }
    }
    /// The phone that was on most recently, remembered across launches.
    private var lastPhone = UserDefaults.standard.string(forKey: "lastPhone") {
        didSet { if lastPhone != oldValue { UserDefaults.standard.set(lastPhone, forKey: "lastPhone") } }
    }
    @Published var activeSerial: String? = nil {
        didSet { followNotifications() }
    }
    /// Show the phone's notifications as the Mac's own.
    @Published var macNotifications = UserDefaults.standard.object(forKey: "macNotifications") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(macNotifications, forKey: "macNotifications")
            followNotifications()
        }
    }
    private func followNotifications() {
        // Not on the way out: the feed asks after the phone through adb.
        NotificationRelay.shared.follow(macNotifications && !quitting ? activeSerial : nil)
    }
    /// The profile whose "+" list is open on home.
    @Published var addingToProfile: Int? = nil
    /// False until the first look at which phones exist: "there are none" and
    /// "not asked yet" must not show the same thing.
    @Published var phonesLoaded = false
    /// Names people gave their profiles, by phone and profile ("phone/0").
    /// Android lets only a system app rename one, so they live here.
    @Published var profileNames: [String: String] =
        (UserDefaults.standard.dictionary(forKey: "profileNames") as? [String: String]) ?? [:] {
        didSet { UserDefaults.standard.set(profileNames, forKey: "profileNames") }
    }
    @Published var activeApps: [HomeApp] = []
    @Published var runningAVDNames: Set<String> = []
    /// The phone currently starting, if any; the home screen shows its progress.
    @Published var boot: BootRun? = nil
    /// Last-known apps, so the home grid survives the phone being off.
    @Published var cachedApps: [HomeApp] = AppModel.loadCachedApps() {
        didSet {
            guard cachedApps != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(cachedApps), forKey: "cachedApps")
        }
    }

    private static func loadCachedApps() -> [HomeApp] {
        guard let data = UserDefaults.standard.data(forKey: "cachedApps") else {
            // Written by versions that only knew package names.
            return (UserDefaults.standard.stringArray(forKey: "cachedPackages") ?? [])
                .map { HomeApp(packageName: $0, userId: 0) }
        }
        return (try? JSONDecoder().decode([HomeApp].self, from: data)) ?? []
    }

    /// What the home grid shows: live list when the phone is on,
    /// last-known list when it's off.
    var homeApps: [HomeApp] { activeSerial != nil ? activeApps : cachedApps }

    /// Home, one shelf per profile.
    var shelves: [ProfileShelf] {
        profileShelves(users: activeSerial != nil ? identities : [], apps: homeApps)
    }
    
    // Storage statistics
    @Published var hostAppSize = ""
    @Published var hostAvdSize = ""
    @Published var hostTempSize = ""
    @Published var appStorageStats: [EmulatorManager.AppStorageStats] = []
    
    // Variables for creating new phones and identities
    @Published var newName = ""
    /// A name on a page is being typed or edited. Esc then belongs to it:
    /// it drops what was typed, and only the next one leaves the page.
    @Published var editingName = false
    /// Counted up each time Esc drops such a name: the page that holds it
    /// listens, and clears its own.
    @Published private(set) var editsDropped = 0

    /// Esc on a page. One place decides, so the key always does something:
    /// tied to the field instead, it did nothing unless the cursor was in it.
    func escapePage() {
        // A key held down is one Esc, not "drop the name, then leave".
        // (Asked only of a key event: of any other, the question raises.)
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        if editingName {
            editingName = false
            editsDropped += 1
            return
        }
        guard let page = activeApp, page != .screen else { return }
        withAnimation(.easeOut(duration: 0.15)) { activeApp = nil }
    }
    @Published var newProfile = 1 // 1: Phone Portrait, 2: Phone Landscape, 3: Tablet Portrait, 4: Tablet Landscape
    @Published var newAPILevel = EmulatorManager.defaultAPILevel
    /// How much the new phone may hold, in GiB.
    @Published var newStorageGiB = EmulatorManager.defaultStorageGiB

    // Create-time disk awareness: which system images are already downloaded
    // (so we can say "Already downloaded" vs how much a download takes), and how much room is
    // left. Refreshed when the create sheet appears.
    @Published var installedImageLevels: Set<Int> = []
    @Published var freeDiskBytes: Int64 = .max
    /// What Google's list says the chosen Android downloads, once it has
    /// answered; `choice` says which choice the number is for.
    @Published var plannedDownload: (choice: String, bytes: Int64)?
    
    // Clean uninstallation configuration. Destructive boxes start unchecked —
    // an uninstall panel shouldn't sit pre-armed to erase every phone.
    @Published var showUninstallSheet = false
    @Published var uninstallDeleteAVDs = false
    @Published var uninstallSdk = false
    @Published var uninstallTemp = false
    
    // Desktop layout state — system surfaces live in the dock; the home
    // grid belongs to the user's own Android apps.
    enum ActiveApp: String, CaseIterable, Sendable {
        case profiles
        case devices
        case settings
        case screen
    }

    /// Boot phones without a separate emulator window; the phone lives in
    /// the embedded Screen view instead. On by default — the phone belongs
    /// inside andross; the separate window is the opt-out.
    /// Android is being turned off. Nothing is started meanwhile, and what
    /// a half-down phone answers is not taken for its state.
    @Published var stopping = false
    /// andross is on its way out.
    var quitting = false
    /// What was asked for while Android was starting, to do once it is up:
    /// the last such thing, as the person's latest word.
    private var afterStart: (() -> Void)?

    /// Turn Android off and say when it is off.
    @discardableResult
    private func stopAndroid() async -> Int {
        stopping = true
        let count = await Task.detached(priority: .userInitiated) { EmulatorManager.shared.stopAll() }.value
        stopping = false
        activeSerial = nil
        return count
    }

    /// Opening andross is asking for the apps to be reachable.
    @Published var startsAndroidOnOpen = (UserDefaults.standard.object(forKey: "startsAndroidOnOpen") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(startsAndroidOnOpen, forKey: "startsAndroidOnOpen") }
    }
    /// Whether macOS opens andross at login, as macOS has it.
    @Published var opensAtLogin = SMAppService.mainApp.status == .enabled
    /// macOS has andross as a login item its person switched off.
    @Published var loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval

    @Published var headlessBoot = (UserDefaults.standard.object(forKey: "headlessBoot") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(headlessBoot, forKey: "headlessBoot") }
    }

    @Published var rememberWindowPosition = (UserDefaults.standard.object(forKey: "rememberWindowPosition") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(rememberWindowPosition, forKey: "rememberWindowPosition") }
    }
    
    @Published var activeApp: ActiveApp? = nil {
        // Leaving the screen drops any lingering bloom so re-entering starts as
        // the bare notch, never a bar already laid over the phone's status row.
        didSet {
            guard activeApp != .screen else { return }
            if islandExpanded { islandExpanded = false }
            screenIsForApp = false
            if oldValue == .screen, !closingUnvisited { leavePhone() }
        }
    }

    /// Set while the phone's page is closed because the app it opened for
    /// never came up: nobody was at the phone, so there is nothing to take
    /// home, and the key would land on whatever is in front there.
    private var closingUnvisited = false

    /// Nobody is looking at the phone any more, so take it to its home screen.
    /// An app left in front believes it is being read, and stays silent.
    private func leavePhone() {
        guard headlessBoot, let serial = activeSerial else { return }
        phoneCommands.async {
            _ = EmulatorManager.shared.inputKey(serial: serial, key: .home)
        }
    }

    /// "Go home" and "open this" in the order they were asked for. Sent
    /// separately, a late "go home" lands on the app that was just opened.
    private let phoneCommands = DispatchQueue(label: "net.cver.andross.phone-commands", qos: .userInitiated)

    // MARK: Window

    /// What to put back when the window returns.
    private enum Visit { case phone, app(HomeApp) }
    private var interruptedVisit: Visit?
    private var openedApp: HomeApp?

    private var windowIsShowing: Bool {
        mainWindow.map { $0.isVisible && !$0.isMiniaturized } ?? true
    }

    func hideWindow() {
        windowWillDisappear()
        mainWindow?.orderOut(nil)
    }

    /// `restoring: false` when the caller is about to open something of its own.
    func showWindow(restoring: Bool = true) {
        NSApp.activate(ignoringOtherApps: true)
        guard let window = mainWindow else { return }
        if !restoring { interruptedVisit = nil }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        windowDidReturn()
    }

    /// One of the four sizes, from the green light or the View menu. The
    /// window changes shape: the one movement here large enough to be left
    /// out for somebody who has asked for less of it.
    func setWindowSize(tablet: Bool, landscape: Bool) {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(still ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
            isTablet = tablet
            isLandscape = landscape
            refreshStorageStats()
        }
    }

    /// From the menu or ⌘,: the window comes forward on Settings, whatever
    /// it was showing or wherever it had been put away.
    func openSettings() {
        showWindow(restoring: false)
        addingToProfile = nil
        withAnimation(.easeIn(duration: 0.15)) { activeApp = .settings }
    }

    /// Streaming to a window nobody can see is only heat.
    func windowWillDisappear() {
        guard activeApp == .screen else { return }
        interruptedVisit = screenIsForApp ? openedApp.map(Visit.app) ?? .phone : .phone
        activeApp = nil
    }

    func windowDidReturn() {
        guard let visit = interruptedVisit else { return }
        interruptedVisit = nil
        guard activeSerial != nil, activeApp == nil else { return }
        switch visit {
        case .phone: openScreen()
        case .app(let app): launchApp(app)
        }
    }

    /// The screen was opened by tapping an app, not to use the phone itself.
    private(set) var screenIsForApp = false

    /// The island's bloom, driven from `ChipHostView`'s tracking area rather
    /// than a SwiftUI hover: idle, the host hit-tests through the island (every
    /// press a finger on the phone), so `.onHover` never fires. Dwelling on the
    /// notch sets this true and the island morphs into the Mac's bar. Home keeps
    /// its bar open regardless via `alwaysExpanded`. See the spec doc.
    @Published var islandExpanded = false

    /// The size/rotation picker anchored to the green light. Lives on the model
    /// because the green light and the menu render in different hosting views.
    @Published var sizeMenuVisible = false

    /// Mutes the streamed phone's audio — the island's stand-in for the ring/
    /// silent switch. Lives on the model because the island button that flips it
    /// and the AudioPlayer that honours it are worlds apart; persisted so the
    /// phone stays as loud or as quiet as you last left it. Applied via the
    /// player's gain, so muting never interrupts the stream.
    @Published var audioMuted = UserDefaults.standard.bool(forKey: "audioMuted") {
        didSet { UserDefaults.standard.set(audioMuted, forKey: "audioMuted") }
    }

    // Default to Phone Portrait on launch
    @Published var isTablet = false
    @Published var isLandscape = false

    /// The app's one window, handed over by WindowConfigurator. Weak: the model
    /// outlives the window and has no business keeping it alive.
    weak var mainWindow: NSWindow?

    /// Width / height of the live stream, published by the embedded screen the
    /// moment scrcpy reports the session's real dimensions. While the screen is
    /// open the window takes its shape from this instead of the size preset —
    /// that is what keeps the phone bar-free on any device.
    @Published var streamAspect: CGFloat?

    var currentWidth: CGFloat { currentWindowSize.width }
    var currentHeight: CGFloat { currentWindowSize.height }

    /// The preset picks the size; an open screen picks the shape.
    private var currentWindowSize: CGSize {
        let preset = phoneWindowSize(isTablet: isTablet, isLandscape: isLandscape)
        guard activeApp == .screen, let streamAspect else { return preset }
        let fit = embeddedScreenWindowSize(deviceAspect: streamAspect,
                                           longSide: max(preset.width, preset.height))
        return fit.window == .zero ? preset : fit.window
    }

    private var logBuffer = LogBuffer()
    private var refreshTimer: Timer?

    init() {
        loadPersistedLogs()
        loadSavedIcons()
        Task {
            await loadPhones()
            startAndroidOnOpen()
        }
        refreshStorageStats()

        // Keep the home screen in sync with reality: a phone booted from
        // here takes a minute to come up, and one stopped from inside the
        // phone window disappears — poll cheaply instead of going stale.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshIdentities()
            }
        }
        // Note: no deinit invalidation — AppModel is the root StateObject and
        // lives for the app's lifetime; the weak self keeps the timer inert
        // if that ever changes.
    }
    
    func refreshAVDs() {
        Task { await loadPhones() }
    }

    /// The same, for a caller that goes on to use the list.
    func loadPhones() async {
        await Task.detached(priority: .userInitiated) {
            let list = EmulatorManager.shared.listAVDs()
            let names = EmulatorManager.shared.avdDisplayNames(for: list)
            let images = Dictionary(uniqueKeysWithValues: Set(list).compactMap { name in
                EmulatorManager.shared.systemImageSysdir(ofAVD: name).map { (name, $0) }
            })
            await MainActor.run {
                self.avds = list
                self.phonesLoaded = true
                self.systemImageOfPhone = images
                self.avdDisplayNames = names
                if self.selectedAVD == nil {
                    self.selectedAVD = list.first
                }
                // Invariant: no phones → no home-grid cache. Enforced on every
                // refresh (not just on delete) so a phone removed in a past
                // session can't leave ghost tiles that boot nothing.
                if list.isEmpty {
                    self.cachedApps = []
                }
            }
        }.value
        refreshIdentities()
    }
    
    /// The name to show for an AVD id — its stored display name, or the id
    /// itself when none was set (older phones, or names that were already clean).
    func displayName(for id: String) -> String {
        avdDisplayNames[id] ?? id
    }

    /// Display name of the running phone (activeDeviceName holds the id).
    var activeDisplayName: String { displayName(for: activeDeviceName) }

    func log(_ message: String, transient: Bool = false) {
        logBuffer.append(message, transient: transient)
        logs = logBuffer.lines
        // Persist permanent lines only — transient (\r progress) lines would
        // flood the file. This is the breadcrumb that survives a restart, so a
        // failure can be read back instead of reproduced.
        if !transient { AppModel.persistLog(message) }
    }

    func clearLogs() {
        logBuffer.clear()
        logs = logBuffer.lines
        AppModel.logFileQueue.async { try? Data().write(to: AppModel.logFileURL) }
    }

    // MARK: - Persistent activity log (~/.andross_tmp/andross.log)

    // Pure file I/O with no actor state — kept `nonisolated` so the serial
    // queue's @Sendable closures can touch it without tripping strict
    // concurrency (CI builds with complete checking and treats it as an error).
    nonisolated static let logFileURL: URL = {
        let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".andross_tmp")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("andross.log")
    }()
    nonisolated static let logFileQueue = DispatchQueue(label: "andross.logfile")

    /// Append one timestamped line, capping the file so it can't grow forever.
    nonisolated static func persistLog(_ message: String) {
        let url = logFileURL
        logFileQueue.async {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
            let line = "[\(fmt.string(from: Date()))] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            let fm = FileManager.default
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                handle.seekToEndOfFile()
                handle.write(data)
            } else {
                try? data.write(to: url)
            }
            // Trim to the last 128 KB once past 256 KB.
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int, size > 256 * 1024,
               let all = try? Data(contentsOf: url) {
                try? all.suffix(128 * 1024).write(to: url)
            }
        }
    }

    /// Seed the in-app log from the file on launch, so past sessions' activity
    /// (and failures) are visible in Settings → Advanced → Activity without reproducing.
    private func loadPersistedLogs() {
        guard let text = try? String(contentsOf: AppModel.logFileURL, encoding: .utf8) else { return }
        let recent = text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .suffix(50)
        for line in recent { logBuffer.append(line) }
        logs = logBuffer.lines
    }
    
    /// Load the installed system images and which are in use, for the reclaim
    /// list in Settings.
    func refreshSystemImages() {
        Task.detached(priority: .userInitiated) {
            let images = EmulatorManager.shared.installedSystemImages()
            let inUse = EmulatorManager.shared.systemImageSysdirsInUse()
            await MainActor.run {
                self.systemImages = images
                self.imagesInUse = inUse
            }
        }
    }

    /// Whether a phone still depends on this image (so removal is blocked).
    func isImageInUse(_ image: InstalledImage) -> Bool {
        imagesInUse.contains { $0.hasPrefix(image.sysdirPrefix) }
    }

    /// Reclaim a system image after confirmation. Refuses if a phone still
    /// needs it; otherwise uninstalls via sdkmanager and refreshes the list.
    func removeSystemImage(_ image: InstalledImage) {
        guard !isImageInUse(image) else { return }
        let label = AppCatalog.androidVersionName(apiLevel: image.apiLevel)
        let alert = NSAlert()
        alert.messageText = "Remove \(label)?"
        alert.informativeText = "This frees \(humanBytes(image.sizeBytes)). You can download it again anytime by creating a phone on that version."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        log("Removing \(label)…")
        Task.detached(priority: .userInitiated) {
            let ok = EmulatorManager.shared.removeSystemImage(image)
            await MainActor.run {
                self.log(ok ? "Removed \(label), freeing \(humanBytes(image.sizeBytes))."
                            : "Couldn't remove \(label).")
                self.refreshSystemImages()
                self.refreshStorageStats()
            }
        }
    }

    func refreshStorageStats() {
        Task.detached(priority: .background) {
            let home = NSHomeDirectory()

            // 1. Get andross app size from its own bundle (wherever it lives)
            let appSize = EmulatorManager.shared.getDirectorySize(path: Bundle.main.bundlePath)
            
            // 2. Get AVD size (~/.android)
            let avdPath = URL(fileURLWithPath: home).appendingPathComponent(".android").path
            let avdSize = EmulatorManager.shared.getDirectorySize(path: avdPath)
            
            // 3. Get temp size (~/.andross_tmp)
            let tempPath = URL(fileURLWithPath: home).appendingPathComponent(".andross_tmp").path
            let tempSize = EmulatorManager.shared.getDirectorySize(path: tempPath)
            
            // Format sizes — a dash for nothing, not ByteCountFormatter's
            // literal "Zero KB", which reads like an error string.
            let appSizeStr = humanBytes(appSize)
            let avdSizeStr = humanBytes(avdSize)
            let tempSizeStr = humanBytes(tempSize)
            
            // 4. The first profile's third-party packages, if a phone is on
            var statsList: [EmulatorManager.AppStorageStats] = []
            let serial = await MainActor.run { self.activeSerial }

            if let serial {
                let packages = EmulatorManager.shared.listThirdPartyPackages(serial: serial, userId: 0)
                for pkg in packages {
                    if let stats = EmulatorManager.shared.getAppStorageStats(serial: serial, packageName: pkg, userId: 0) {
                        statsList.append(stats)
                    }
                }
            }
            
            await MainActor.run {
                self.hostAppSize = appSizeStr
                self.hostAvdSize = avdSizeStr
                self.hostTempSize = tempSizeStr
                self.appStorageStats = statsList
            }
        }
    }
    
    // MARK: - Identity Management
    
    func refreshIdentities() {
        guard !quitting else { return }
        let given = profileNames
        let namesAsOf = namesChanged
        Task.detached(priority: .userInitiated) {
            let manager = EmulatorManager.shared
            let running = manager.runningAVDs()
            let serial = running.first?.serial
            let phone = running.first?.avdName ?? ""

            var users: [EmulatorManager.AndroidUser] = []
            var apps: [HomeApp] = []
            if let serial {
                users = manager.listUsers(serial: serial).map {
                    EmulatorManager.AndroidUser(
                        userId: $0.userId,
                        name: profileName(userId: $0.userId, androidName: $0.name, given: given["\(phone)/\($0.userId)"]),
                        isRunning: $0.isRunning)
                }
                apps = AndrossCore.homeApps(users: users) { userId in
                    manager.listThirdPartyPackages(serial: serial, userId: userId)
                }
            }

            await MainActor.run {
                // adb sees a phone well before Android is ready, and one that is
                // half up answers every question with "nothing": no users, no
                // apps. Taking that at face value emptied the home grid.
                guard self.boot == nil || self.boot?.end == .up else { return }
                // One on its way down answers the same way.
                guard !self.stopping, !self.quitting else { return }
                // A name changed while this was looking: look again with it.
                guard namesAsOf == self.namesChanged else {
                    self.refreshIdentities()
                    return
                }
                if serial == nil { self.addingToProfile = nil }

                // Only re-run the (du-heavy) storage scan when the device
                // state actually changed — this runs on a 6s poll.
                let changed = self.activeSerial != serial
                    || self.activeApps != apps

                self.activeSerial = serial
                if self.identities != users { self.identities = users }
                self.activeApps = apps
                if let serial {
                    self.readIcons(of: apps.map(\.packageName), serial: serial)
                } else {
                    self.iconsAsked = []
                    self.iconMisses = 0
                }
                self.activeDeviceName = running.first?.avdName ?? ""
                self.runningAVDNames = Set(running.map { $0.avdName })
                if serial != nil, !users.isEmpty {
                    self.cachedApps = apps
                }
                if changed {
                    self.refreshStorageStats()
                }
            }
        }
    }

    func createIdentity(name: String) {
        guard !name.isEmpty else { return }
        guard let serial = activeSerial else {
            log("No phone is running — start one first.")
            return
        }
        log("Adding profile [\(name)]…")

        Task.detached(priority: .userInitiated) {
            if let user = EmulatorManager.shared.createUser(serial: serial, name: name) {
                await MainActor.run {
                    self.forgetProfileNames(phone: self.activeDeviceName, userId: user.userId)
                    self.refreshIdentities()
                    self.log("Profile [\(name)] is ready. Add an app to it to get a copy with its own login.")
                }
            } else {
                // Read now: the page offers no second one, so this is for a
                // phone whose list here had not caught up, as when two are
                // asked for one right after the other.
                let hasBoth = EmulatorManager.shared.listUsers(serial: serial).count >= 2
                await MainActor.run {
                    self.log("Couldn't add profile [\(name)].")
                    self.refreshIdentities()
                }
                await self.askOutsideJobs {
                    // Said where it was asked for: the log is three taps away.
                    let alert = NSAlert()
                    alert.messageText = "“\(name)” couldn't be added"
                    if hasBoth {
                        alert.informativeText = "Android runs one profile beside the first, and this phone has it."
                    } else {
                        alert.informativeText = "Android didn't accept it. Settings → Advanced → Activity has the details."
                    }
                    alert.addButton(withTitle: "OK")
                    alert.runModal()
                }
            }
        }
    }

    /// Names outlive nothing: a profile's goes when it is erased, a phone's
    /// profiles' go when the phone does. A new one may get the same number, or
    /// the same phone id, and would otherwise wear a dead one's name.
    func forgetProfileNames(phone: String, userId: Int? = nil) {
        guard !phone.isEmpty else { return }
        if let userId {
            profileNames["\(phone)/\(userId)"] = nil
        } else {
            profileNames = profileNames.filter { !$0.key.hasPrefix("\(phone)/") }
        }
        namesChanged += 1
    }

    /// Counts changes to the names, so a look at the phone that began before
    /// one does not put the old name back.
    private var namesChanged = 0

    /// Give a profile the name people know it by. An empty name gives it back
    /// the one it had.
    /// Give a phone another name. An empty one changes nothing: a phone
    /// with no name would show the name of its folder.
    func renamePhone(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != displayName(for: id) else { return }
        Task {
            let ok = await Task.detached { EmulatorManager.shared.renamePhone(id, to: trimmed) }.value
            if !ok { self.log("[\(self.displayName(for: id))] couldn't be renamed: its settings couldn't be written.") }
            await self.loadPhones()
        }
    }

    func renameProfile(id: Int, to name: String) {
        guard !activeDeviceName.isEmpty else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        profileNames["\(activeDeviceName)/\(id)"] = trimmed.isEmpty ? nil : trimmed
        namesChanged += 1
        refreshIdentities()
    }

    /// Take one profile's copy of an app off the phone. Android erases what
    /// the app kept along with it, and nothing of that goes to the Trash,
    /// so it is asked for twice and said exactly.
    func removeApp(_ app: HomeApp) {
        guard let serial = activeSerial, boot == nil, !stopping else { return }
        let name = AppCatalog.displayName(for: app.packageName)
        let elsewhere = homeApps
            .filter { $0.packageName == app.packageName && $0.userId != app.userId }
            .compactMap(\.profileName)
        let alert = NSAlert()
        alert.messageText = app.profileName.map { "Remove \(name) from “\($0)”?" } ?? "Remove \(name)?"
        alert.informativeText = "The app will be removed, with its login and everything it keeps on this phone."
            + (elsewhere.isEmpty ? "" : " Its copy in \(elsewhere.formatted(.list(type: .and))) stays.")
            + " This can't be undone."
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Remove").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }

        log("Removing \(name)…")
        Task.detached(priority: .userInitiated) {
            let ok = EmulatorManager.shared.removeApp(serial: serial, packageName: app.packageName, userId: app.userId)
            await MainActor.run {
                self.log(ok ? "Removed \(name)." : "Couldn't remove \(name).")
                guard ok else {
                    // Not in the middle of a quit, where "no" is only the
                    // phone going down.
                    guard !self.quitting else { return }
                    // Said where it was asked for, as for a profile that
                    // couldn't be added: otherwise the icon just stays. Only
                    // what is known is said: no answer is not "still there".
                    // Home is read again behind the alert, which is why it
                    // is not opened from inside this job.
                    self.refreshIdentities()
                    Task { @MainActor in
                        await self.askOutsideJobs {
                            guard !self.quitting else { return }
                            let alert = NSAlert()
                            alert.messageText = "Android didn't confirm removing \(name)"
                            // With Android off, home shows what it remembers.
                            alert.informativeText = self.activeSerial != nil
                                ? "Home shows what is still there."
                                : "Home shows what is still there once Android is on again."
                            alert.addButton(withTitle: "OK")
                            alert.runModal()
                        }
                    }
                    return
                }
                if self.openedApp == app { self.openedApp = nil }
                self.refreshIdentities()
            }
        }
    }

    func deleteIdentity(id: Int) {
        guard id != 0 else { return } // Android keeps its first profile
        guard let serial = activeSerial else { return }

        // Unlike a phone, a profile can't go to the Trash: Android erases it in
        // place, logins and chats included. So it has to be asked for twice.
        let name = identities.first { $0.userId == id }?.name ?? "this profile"
        let alert = NSAlert()
        let count = activeApps.filter { $0.userId == id }.count
        alert.messageText = "Erase “\(name)” and everything in it?"
        alert.informativeText = (count == 0 ? "This profile" : count == 1 ? "Its app, with its login and everything in it," : "Its \(count) apps, with their logins and everything in them,")
            + " will be erased. The other profile keeps its own. This can't be undone."
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Erase Profile").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }

        log("Erasing profile [\(name)]…")
        Task.detached(priority: .userInitiated) {
            let ok = EmulatorManager.shared.deleteUser(serial: serial, id: id)
            await MainActor.run {
                if ok {
                    self.log("Profile erased.")
                    // Android hands a freed number to the next profile, which
                    // must not inherit this one's name.
                    self.forgetProfileNames(phone: self.activeDeviceName, userId: id)
                    if self.addingToProfile == id { self.addingToProfile = nil }
                    self.refreshIdentities()
                } else {
                    self.log("Couldn't erase the profile.")
                }
            }
        }
    }

    /// The one way a phone gets started: disk preflight, spawn, then see it
    /// through, with the boot stage on screen from the press to the end.
    ///
    /// `work` runs as soon as Android is up, off the main actor and behind the
    /// closing animation, so the animation is never what you are waiting for.
    /// `finish` runs once both are done and gets `work`'s answer.
    ///
    /// `unasked` is a start nobody pressed for: it takes nobody away from
    /// what they are looking at, and a failure is logged, not announced.
    private func bootPhone(_ name: String, caption: String, unasked: Bool = false,
                           work: @escaping @Sendable (String) -> Bool = { _ in true },
                           finish: @escaping @MainActor (String, Bool) -> Void) {
        guard boot == nil, !quitting else { return }
        guard !stopping else {
            log("Android is still turning off. Try again in a moment.")
            return
        }
        selectedAVD = name
        lastPhone = name
        let shown = displayName(for: name)

        // A phone whose Android is not on this Mac: one made elsewhere, or
        // kept when Android was removed. Starting it is how Android comes back.
        if let kind = EmulatorManager.shared.systemImageSysdir(ofAVD: name).flatMap(AndrossParse.androidKind(fromSysdir:)),
           EmulatorManager.shared.needsDownload(tag: kind.tag, apiLevel: kind.apiLevel) {
            Task {
                if await self.obtainAndroid(tag: kind.tag, apiLevel: kind.apiLevel,
                                            startNeeds: EmulatorManager.shared.freeBytesNeeded(toStart: name),
                                            for: "Starting [\(shown)]…") {
                    self.bootPhone(name, caption: caption, work: work, finish: finish)
                }
            }
            return
        }

        // The emulator refuses to start without room: a little for a phone
        // that has run, a great deal the first time. Said here with the
        // numbers, not found as a phone that never appears.
        let free = EmulatorManager.shared.availableDiskBytes()
        let needed = EmulatorManager.shared.freeBytesNeeded(toStart: name)
        if free < needed {
            presentDiskShortage(action: needed > EmulatorManager.minBootFreeBytes ? "Starting a phone for the first time" : "Starting a phone",
                                needed: needed, free: free)
            return
        }

        log("Starting [\(shown)]…")
        guard let observation = EmulatorManager.shared.startAVDObserved(name: name, headless: headlessBoot) else {
            presentLaunchFailure(name: shown, reason: "Android isn't on this Mac, and this phone doesn't say which one it needs.")
            return
        }
        let run = BootRun(avdName: name, caption: caption)
        afterStart = nil
        withAnimation(.easeIn(duration: 0.15)) {
            boot = run
            if !unasked { activeApp = nil }
        }

        Task.detached(priority: .userInitiated) {
            let outcome = EmulatorManager.shared.awaitLaunchOutcome(observation)
            // Stopped by hand in the meantime: nothing left to report.
            guard await self.endBoot(run.id, up: { if case .booted = outcome { true } else { false } }()) else { return }

            let reason: String
            switch outcome {
            case .booted(let serial):
                await MainActor.run {
                    self.activeSerial = serial
                    self.log("[\(shown)] is up.")
                    self.refreshIdentities()
                }
                async let shownInFull: Void? = try? Task.sleep(for: .seconds(LogoMotion.finishDuration + 0.3))
                let ok = work(serial)
                _ = await shownInFull
                await MainActor.run {
                    guard self.boot?.id == run.id else { return }
                    withAnimation(.easeOut(duration: 0.15)) { self.boot = nil }
                    finish(serial, ok)
                    // Something asked for while this was starting.
                    let waiting = self.afterStart
                    self.afterStart = nil
                    waiting?()
                }
                return
            case .failed(let why):
                reason = why
            case .timedOut:
                reason = "The phone didn't finish starting in time. Settings → Advanced → Activity has the details."
            }
            try? await Task.sleep(for: .seconds(LogoMotion.failDuration))
            await MainActor.run {
                guard self.boot?.id == run.id else { return }
                self.boot = nil
                self.afterStart = nil
                // A start cut short by quitting did not fail: nothing to
                // say, and nothing more to ask adb.
                guard !self.quitting else { return }
                self.refreshIdentities()
                self.log("Couldn't start [\(shown)] — \(reason)")
                if !unasked { self.presentLaunchFailure(name: shown, reason: reason) }
            }
        }
    }

    /// Record how a boot ended; false if it is no longer the one on screen.
    private func endBoot(_ id: UUID, up: Bool) -> Bool {
        guard boot?.id == id else { return false }
        boot?.end = up ? .up : .failed
        boot?.endedAt = Date()
        return true
    }

    /// Tile tapped while the phone is off: boot it, then launch the app —
    /// the user never has to think about "booting a phone".
    func bootAndLaunch(_ app: HomeApp) {
        guard let name = targetPhone else {
            activeApp = nil
            return
        }
        // Android is on its way up already: the app opens when it is there.
        if boot != nil {
            afterStart = { self.launchApp(app) }
            return
        }
        openedApp = app
        let appName = AppCatalog.displayName(for: app.packageName)
        bootPhone(name, caption: "Opening \(appName)…", work: { serial in
            let manager = EmulatorManager.shared
            // Android that has just been turned on has its first user in
            // front (seen once, on Android 14, with another in front before).
            return manager.launchUntilForeground(serial: serial, packageName: app.packageName, userId: app.userId)
        }, finish: { _, launched in
            if !launched {
                self.log("\(appName) didn't open — click it again.")
            } else if self.headlessBoot {
                self.openScreen(forApp: true)
            }
        })
    }

    /// An .apk arrived from Finder. Install it — booting the phone first
    /// if needed.
    func handleIncomingAPK(_ url: URL) {
        if boot != nil {
            log("Installing \(url.lastPathComponent) once Android is up.")
            afterStart = { self.installAPK(at: url) }
            return
        }
        if activeSerial != nil {
            installAPK(at: url)
            return
        }
        guard let name = targetPhone else {
            log("Set up Android first, then open the .apk again.")
            activeApp = nil
            return
        }
        bootPhone(name, caption: "Starting the phone to install \(url.lastPathComponent)…") { _, _ in
            self.installAPK(at: url)
        }
    }

    /// Open the embedded screen for the running phone. Per the "show me my
    /// phone" choice, this mirrors whatever is on the phone — including
    /// Android's own home screen — rather than refusing when no app is in the
    /// foreground. (The thin-shell-as-launcher idea returns once there are apps
    /// to launch into; an empty phone has nothing to shell over.)
    func openScreen(forApp: Bool = false) {
        guard activeSerial != nil else { return }
        guard windowIsShowing else {
            // Nobody is looking. Keep it for when they are, and don't leave an
            // app in front that would take itself as being read.
            interruptedVisit = forApp ? openedApp.map(Visit.app) ?? .phone : .phone
            leavePhone()
            return
        }
        screenIsForApp = forApp
        withAnimation(.easeIn(duration: 0.15)) { activeApp = .screen }
    }

    /// Boot a phone, then slide into its screen.
    /// Start Android because andross was opened, and only when there is
    /// nothing to ask first: a phone, its Android on this Mac, room to start.
    /// Otherwise home says Android is off, as it did before.
    private func startAndroidOnOpen() {
        guard startsAndroidOnOpen, boot == nil, activeSerial == nil, let name = targetPhone else { return }
        Task.detached(priority: .userInitiated) {
            let manager = EmulatorManager.shared
            guard manager.runningAVDs().isEmpty,
                  let kind = manager.systemImageSysdir(ofAVD: name).flatMap(AndrossParse.androidKind(fromSysdir:)),
                  !manager.needsDownload(tag: kind.tag, apiLevel: kind.apiLevel),
                  manager.availableDiskBytes() >= manager.freeBytesNeeded(toStart: name) else { return }
            await MainActor.run {
                guard self.boot == nil, self.activeSerial == nil, !self.isCreating else { return }
                self.bootPhone(name, caption: "Starting Android…", unasked: true) { _, _ in }
            }
        }
    }

    /// Settings: have macOS open andross at login, or stop.
    func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log("Opening at login couldn't be turned \(on ? "on" : "off"): \(error.localizedDescription)")
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
        loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    }

    /// The waiting screen while Android shuts down before andross quits.
    func showTurningOff() {
        progressMessage = "Turning Android off…"
        progressDetail = "Apps get a moment to save what they were doing."
        progressFraction = nil
        isCreating = true
    }

    func launchPhone(_ name: String) {
        bootPhone(name, caption: "Starting \(displayName(for: name))…") { _, _ in
            if self.headlessBoot { self.openScreen() }
        }
    }

    /// The phone the dock acts on: the running one, else the one that would start.
    var targetPhone: String? {
        resolveTargetDevice(isRunning: activeSerial != nil, activeDeviceName: activeDeviceName,
                            lastUsed: lastPhone, selectedAVD: selectedAVD, avds: avds)
    }

    /// Dock: the phone itself, started first if it is off.
    func openPhone() {
        if activeSerial != nil {
            openScreen()
        } else if let name = targetPhone {
            launchPhone(name)
        } else {
            activeApp = nil
        }
    }

    var appSource: AppSource {
        // Before there is a phone, the store the next one gets by default.
        guard let name = targetPhone else { return .playStore }
        return AppSource(systemImage: systemImageOfPhone[name],
                         packages: homeApps.filter { $0.userId == 0 }.map(\.packageName))
    }

    /// Dock: get more apps, from whatever this phone has.
    func openAppSource() {
        guard targetPhone != nil else {
            activeApp = nil
            return
        }
        if let store = appSource.packageName {
            // Always the first profile's: the tile must not depend on which
            // profile happened to be in front last. Others get apps through "+".
            let app = HomeApp(packageName: store, userId: 0)
            if activeSerial != nil { launchApp(app) } else { bootAndLaunch(app) }
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "apk")].compactMap { $0 }
        panel.prompt = "Install"
        if panel.runModal() == .OK, let url = panel.url { handleIncomingAPK(url) }
    }

    /// Jump back into an already-running phone: resolve its serial (it may not
    /// be the currently-active one) and open its screen.
    func showRunningPhone(_ name: String) {
        selectedAVD = name
        Task.detached(priority: .userInitiated) {
            let match = EmulatorManager.shared.runningAVDs().first { $0.avdName == name }
            await MainActor.run {
                if let match {
                    self.activeSerial = match.serial
                    self.refreshIdentities()
                    self.openScreen()
                } else if self.activeSerial != nil {
                    self.openScreen()
                } else {
                    self.log("[\(self.displayName(for: name))] isn't reachable right now.")
                }
            }
        }
    }

    /// Dock power button: boots the selected phone when everything is off,
    /// shuts everything down when a phone is running.
    func togglePower() {
        if activeSerial != nil || boot != nil {
            let wasStarting = boot != nil
            log(wasStarting ? "Stopping the phone before it finishes starting…" : "Shutting down all phones…")
            boot = nil
            afterStart = nil
            Task {
                let count = await self.stopAndroid()
                self.log(count > 0 ? "Stopped \(count) phone(s)."
                         : wasStarting ? "Stopped." : "No phone is running.")
                self.refreshIdentities()
            }
        } else if let name = targetPhone {
            launchPhone(name)
        } else {
            // Nothing to start yet: home carries the way forward.
            activeApp = nil
        }
    }

    func shutDownPhone() {
        guard !stopping else { return }
        log("Shutting the phone down…")
        Task {
            let count = await self.stopAndroid()
            self.log(count > 0 ? "Phone shut down." : "No phone is running.")
            self.refreshIdentities()
        }
    }

    /// Settings: keep the phone inside andross or give it a window of its own.
    /// The emulator takes this only at start, so a running phone has to restart,
    /// and that is asked first.
    func setPhoneInside(_ inside: Bool) {
        // A refusal is published too: the switch has already moved under
        // the pointer, and has to be drawn again where the setting is.
        guard inside != headlessBoot, boot == nil else { objectWillChange.send(); return }
        if activeSerial != nil {
            let alert = NSAlert()
            alert.messageText = "Restart the phone?"
            alert.informativeText = "\(activeDisplayName) has to restart to \(inside ? "move inside andross" : "open in its own window"). It keeps its apps and data, but shows no notifications until it is back."
            alert.addButton(withTitle: "Restart")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { objectWillChange.send(); return }
        }
        toggleHeadedHeadless()
    }

    /// Toggle headed/headless mode and reboot the phone if running.
    private func toggleHeadedHeadless() {
        guard boot == nil else { return }
        guard let name = targetPhone else {
            headlessBoot.toggle()
            return
        }
        let serial = activeSerial
        
        headlessBoot.toggle()
        let targetHeadless = headlessBoot // Capture on the MainActor to prevent isolation compilation error
        
        if serial != nil {
            log("Restarting [\(displayName(for: name))] \(targetHeadless ? "inside andross" : "in its own window")…")
            Task {
                await self.stopAndroid()
                self.launchPhone(name)
            }
        } else {
            log("Phones will open \(targetHeadless ? "inside andross" : "in their own window").")
        }
    }

    // MARK: App icons

    /// Package → the app's own icon. Kept on disk, so the home screen looks the
    /// same while the phone is off.
    @Published private var appIcons: [String: NSImage] = [:]
    private var iconsAsked: Set<String> = []
    private var iconMisses = 0
    private static let iconFolder = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".andross_tmp/icons", isDirectory: true)

    func icon(for packageName: String) -> NSImage? { appIcons[packageName] }

    private func loadSavedIcons() {
        for package in Set(cachedApps.map(\.packageName)) where AndrossParse.isPackageName(package) {
            appIcons[package] = NSImage(contentsOf: Self.iconFolder.appendingPathComponent(package + ".png"))
        }
    }

    /// Once per phone start, and again when an app is added: an update may bring
    /// a new icon, but not every six seconds.
    private func readIcons(of packages: [String], serial: String) {
        let wanted = Set(packages)
        guard !wanted.isSubset(of: iconsAsked), iconMisses < 3 else { return }
        iconsAsked = wanted
        Task.detached(priority: .utility) {
            let icons = EmulatorManager.shared.appIcons(serial: serial, packages: packages)
            let folder = await Self.iconFolder
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (package, png) in icons {
                try? png.write(to: folder.appendingPathComponent(package + ".png"), options: .atomic)
            }
            await MainActor.run {
                if icons.isEmpty {
                    self.iconsAsked = []
                    self.iconMisses += 1
                }
                for (package, png) in icons { self.appIcons[package] = NSImage(data: png) }
            }
        }
    }

    func launchApp(_ app: HomeApp) {
        guard let serial = activeSerial else { return }
        let name = AppCatalog.displayName(for: app.packageName)
        Composer.shared.forget()   // text kept for one app is not for the next
        openedApp = app
        interruptedVisit = nil
        log("Opening \(name)…")
        // How the phone's page stood before this, to put it back if the app
        // cannot be opened.
        let pageWasUp = activeApp == .screen, pageWasForApp = screenIsForApp
        phoneCommands.async {
            let manager = EmulatorManager.shared
            // Both of the phone's profiles show on the first user's screen.
            // If another Android user is in front, made and gone to in
            // Android itself, an app opened now would open for nobody. Read
            // at the moment it matters, and only read: andross does not move
            // Android's users about. Asked to while another change of user
            // was under way, Android took two minutes to refuse, or said yes
            // and ended somewhere else (measured).
            guard manager.currentUserId(serial: serial) == 0 else {
                Task { @MainActor in
                    // The page that follows the app onto the screen opened
                    // meanwhile; there is no app on it to follow. Somebody who
                    // was at the phone already stays there, as they were.
                    if self.openedApp == app {
                        self.interruptedVisit = nil
                        if self.activeApp == .screen, self.screenIsForApp {
                            if pageWasUp {
                                self.screenIsForApp = pageWasForApp
                            } else {
                                self.closingUnvisited = true
                                withAnimation(.easeOut(duration: 0.15)) { self.activeApp = nil }
                                self.closingUnvisited = false
                            }
                        }
                    }
                    await self.sayAnotherUserIsInFront(opening: name)
                }
                return
            }
            let ok = manager.launchApp(serial: serial, packageName: app.packageName, userId: app.userId)
            Task { @MainActor in
                if !ok { self.log("Couldn't open \(name).") }
            }
        }
        // With no separate emulator window, follow the app onto the screen.
        if headlessBoot {
            openScreen(forApp: true)
        }
    }

    func installAPK(at url: URL) {
        guard let serial = activeSerial else {
            log("No phone is running — start one before installing.")
            return
        }
        let apkSize = EmulatorManager.shared.getFileSize(path: url.path)
        let sizeStr = ByteCountFormatter.string(fromByteCount: apkSize, countStyle: .file)
        log("Installing \(url.lastPathComponent) (\(sizeStr))…")
        let headless = headlessBoot
        Task.detached(priority: .userInitiated) {
            let manager = EmulatorManager.shared
            // Snapshot first so the new package can be named afterwards: `adb
            // install` doesn't say what it installed, and reading the name out
            // of the APK would mean shipping aapt for one string.
            let before = Set(manager.listThirdPartyPackages(serial: serial, userId: 0))
            // Into the first profile only. `adb install` would otherwise put a
            // copy in every profile, and a second copy is something people ask for.
            let ok = manager.installAPK(serial: serial, path: url.path, userId: 0) { line, transient in
                Task { @MainActor in
                    self.log("· " + line, transient: transient)
                }
            }
            guard ok else {
                await MainActor.run {
                    self.log("Installation of \(url.lastPathComponent) failed.")
                    self.refreshIdentities()
                }
                return
            }

            // Drop an app in, land in the app. Anything less makes the user go
            // find what they just installed, on a phone whose home screen this
            // app exists to keep them out of.
            let installed = Set(manager.listThirdPartyPackages(serial: serial, userId: 0))
                .subtracting(before)
                .first
            await MainActor.run {
                self.log("\(url.lastPathComponent) installed.")
                self.refreshIdentities()
                if let installed {
                    self.log("Opening \(AppCatalog.displayName(for: installed))…")
                }
            }
            guard let installed else { return }

            let launched = manager.launchUntilForeground(serial: serial, packageName: installed, userId: 0)
            if !launched, manager.currentUserId(serial: serial) != 0 {
                await self.sayAnotherUserIsInFront(opening: AppCatalog.displayName(for: installed))
                return
            }
            await MainActor.run {
                guard launched else {
                    self.log("\(AppCatalog.displayName(for: installed)) didn't open — click it to try again.")
                    return
                }
                // Only when the phone has no window of its own; otherwise the
                // app is already on screen in it.
                if headless {
                    self.openedApp = HomeApp(packageName: installed, userId: 0)
                    self.openScreen(forApp: true)
                }
            }
        }
    }

    func cloneApp(packageName: String, toUser userId: Int) {
        guard let serial = activeSerial else { return }
        let appName = AppCatalog.displayName(for: packageName)
        let profile = identities.first { $0.userId == userId }?.name ?? "the profile"
        log("Adding \(appName) to [\(profile)]…")
        Task.detached(priority: .userInitiated) {
            let ok = EmulatorManager.shared.cloneApp(serial: serial, packageName: packageName, toUser: userId)
            await MainActor.run {
                if ok {
                    self.log("\(appName) is now in [\(profile)], with its own login and data.")
                    self.refreshIdentities()
                    self.refreshStorageStats()
                } else {
                    self.log("Couldn't add \(appName) to [\(profile)].")
                }
            }
        }
    }
    
    func runCleanUninstall() {
        progressMessage = "Uninstalling…"
        progressDetail = ""
        progressFraction = nil
        isCreating = true
        
        let deleteAVDs = uninstallDeleteAVDs
        let removeSdk = uninstallSdk
        let removeTemp = uninstallTemp
        
        Task.detached(priority: .userInitiated) {
            let manager = EmulatorManager.shared
            
            await MainActor.run { self.progressMessage = "Turning Android off…" }
            // Back only once the phone has let go of its files.
            await self.stopAndroid()
            
            var stayed: [String] = []
            if deleteAVDs {
                await MainActor.run { self.progressMessage = "Moving phones to the Trash…" }
                // Only the phones, and to the Trash: the folder they live in
                // also holds what other Android tools keep.
                for name in manager.listAVDs() {
                    if manager.deleteAVD(name: name) {
                        await MainActor.run { self.forgetProfileNames(phone: name) }
                    } else {
                        stayed.append(await MainActor.run { self.displayName(for: name) })
                    }
                }
            }
            
            if removeSdk {
                await MainActor.run { self.progressMessage = "Removing Android…" }
                if !manager.removeAndroid() {
                    stayed.append("Android")
                    await MainActor.run { self.log("Some of Android couldn't be removed.") }
                }
            }
            
            if removeTemp {
                await MainActor.run { self.progressMessage = "Removing temporary files..." }
                _ = manager.purgeTempFiles()
            }
            
            await MainActor.run {
                self.isCreating = false
                self.selectedAVD = nil
                self.refreshAVDs()
                
                let alert = NSAlert()
                if stayed.isEmpty {
                    alert.messageText = "Uninstall Complete"
                    alert.informativeText = "What you selected has been removed. Drag andross to the Trash to finish."
                    alert.alertStyle = .informational
                } else {
                    alert.messageText = "Not everything could be removed"
                    alert.informativeText = "Still on this Mac: \(stayed.joined(separator: ", ")). Something may have them open; restart the Mac and try again."
                    alert.alertStyle = .warning
                }
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }
    }
    
    // MARK: - AVD Lifecycle
    
    /// Android is Google's, under Google's terms. The person agrees to them;
    /// andross does not agree on their behalf.
    private func agreesToGoogleTerms(for plan: AndroidDownloadPlan) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Android comes from Google"
        alert.informativeText = "andross downloads \(humanBytes(plan.totalBytes)) of Android from Google onto this Mac. By continuing you agree to Google's terms for it, which follow."
        // The terms themselves, as Google's list gives them for exactly what
        // is about to be downloaded — not a link to a page that may differ.
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 460, height: 240)
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.string = plan.licenses.joined(separator: "\n\n\n")
            text.isEditable = false
            text.font = .systemFont(ofSize: 11)
            text.textContainerInset = NSSize(width: 6, height: 6)
        }
        alert.accessoryView = scroll
        // Terms are read from the top. The text is laid out as it comes
        // into view, and the dialog settles its size after this returns, so
        // the place is set once it is on screen.
        if let text = scroll.documentView as? NSTextView {
            nonisolated(unsafe) let view = text
            RunLoop.main.perform(inModes: [.modalPanel, .default]) {
                MainActor.assumeIsolated {
                    if let container = view.textContainer { view.layoutManager?.ensureLayout(for: container) }
                    view.scrollToBeginningOfDocument(nil)
                }
            }
        }
        alert.addButton(withTitle: "Agree and Download")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    ///
    /// With `retry`, the first button tries again and the answer is true
    /// when it was chosen.
    @discardableResult
    private func presentNoDownload(_ text: String, retry: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Android can't be downloaded right now"
        alert.informativeText = text
        alert.alertStyle = .warning
        if retry { alert.addButton(withTitle: "Try Again") }
        alert.addButton(withTitle: retry ? "Cancel" : "OK")
        return alert.runModal() == .alertFirstButtonReturn && retry
    }

    /// Why an app did not come up, when the reason is that Android has
    /// another user in front, with the two ways back.
    func sayAnotherUserIsInFront(opening name: String) async {
        log("Couldn't open \(name): another Android user is in front.")
        await askOutsideJobs {
            let alert = NSAlert()
            alert.messageText = "Another Android user is in front"
            alert.informativeText = "Apps open on the screen of the phone's first user. Go back to that user in Android, or turn Android off and on again, then open \(name)."
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    /// Run a dialog from the run loop itself. One opened from inside a main
    /// actor job holds up every other such job until it is answered —
    /// notifications included — and terms can take a while to read.
    private func askOutsideJobs<Answer: Sendable>(_ ask: @escaping @MainActor () -> Answer) async -> Answer {
        await withCheckedContinuation { continuation in
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { continuation.resume(returning: ask()) }
            }
        }
    }

    /// Make sure this kind of Android is on the Mac, downloading what is
    /// missing: Google's list says what, how big and under which terms; the
    /// person agrees; the waiting screen counts it in. False when it is not
    /// there at the end, and the person has been told why.
    ///
    /// `startNeeds` is the free space the start that follows will want.
    private func obtainAndroid(tag: String, apiLevel: Int, startNeeds: Int64, for headline: String) async -> Bool {
        let manager = EmulatorManager.shared
        guard manager.needsDownload(tag: tag, apiLevel: apiLevel) else { return true }
        guard !isCreating else { return false }
        isCreating = true
        defer { isCreating = false }

        // Terms already agreed to in this attempt are not asked again when
        // a download is tried once more.
        var agreedTerms: Set<String> = []
        while true {
            progressMessage = "Asking Google what to download…"
            progressDetail = ""
            progressFraction = nil

            let plan: AndroidDownloadPlan
            switch await manager.downloadPlan(tag: tag, apiLevel: apiLevel) {
            case .plan(let found):
                plan = found
                // What the screens that state the size go by, in case they
                // asked while the list could not be reached.
                plannedDownload = ("\(tag) \(apiLevel)", found.totalBytes)
            case .unreachable:
                if await askOutsideJobs({ self.presentNoDownload("Google's download server didn't answer. Check the network connection.", retry: true) }) { continue }
                return false
            case .notOffered:
                await askOutsideJobs { self.presentNoDownload("Google isn't offering this version of Android at the moment. Try another one.") }
                return false
            }
            if plan.replaces("emulator"), manager.emulatorInstalled, activeSerial != nil {
                await askOutsideJobs { self.presentNoDownload("This version needs a newer copy of what runs Android, and that can't be swapped while Android is on. Turn Android off and try again.") }
                return false
            }
            // Room for what arrives, and for the first start that follows.
            // What an earlier try left of these files has its room already.
            let needed = max(0, plan.unpackedBytes - manager.bytesArrived(of: plan)) + startNeeds
            let free = manager.availableDiskBytes()
            if free < needed {
                await askOutsideJobs { self.presentDiskShortage(action: "Downloading Android and starting it", needed: needed, free: free) }
                return false
            }
            if !Set(plan.licenses).isSubset(of: agreedTerms) {
                guard await askOutsideJobs({ self.agreesToGoogleTerms(for: plan) }) else { return false }
                agreedTerms.formUnion(plan.licenses)
            }

            progressMessage = headline
            let failure = await manager.download(plan, onDownload: { done, total in
                Task { @MainActor in
                    self.progressFraction = total > 0 ? Double(done) / Double(total) : nil
                    self.progressDetail = "Downloading Android: \(humanBytes(done)) of \(humanBytes(total))"
                }
            }, onProgress: { progress, transient in
                Task { @MainActor in
                    self.log(progress, transient: transient)
                    self.progressDetail = progress
                    self.progressFraction = nil
                }
            })
            guard let failure else { return true }
            guard await askOutsideJobs({ self.presentNoDownload(failure.sentence, retry: true) }) else { return false }
        }
    }

    /// What a phone is unless something else is asked for.
    func resetCreateChoices() {
        newProfile = EmulatorManager.DeviceProfile.phonePortrait.rawValue
        newAPILevel = EmulatorManager.defaultAPILevel
        newStorageGiB = EmulatorManager.defaultStorageGiB
    }

    /// The one button of a first launch: nothing asked but Google's terms,
    /// and it ends with the store open.
    func getStarted() {
        resetCreateChoices()
        newName = "Android"
        createNewPhone()
    }

    func createNewPhone() {
        let displayName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !displayName.isEmpty else { return }
        // A first phone is somebody on the way to their app: it is started
        // and the store opened. A further one is left as it is made.
        let first = avds.isEmpty

        // The user's text is the display name; derive a clean, unique id for
        // the tools (avdmanager only accepts [a-zA-Z0-9._-]).
        let id = uniqueAVDID(from: displayName)

        let profileVal = newProfile
        let apiVal = newAPILevel
        let storageVal = newStorageGiB
        let startNeeds = EmulatorManager.firstStartFreeBytes(storageGiB: storageVal)

        let profile = EmulatorManager.DeviceProfile(rawValue: profileVal) ?? .phonePortrait

        // A new phone has to start once, and the emulator wants room for
        // that whatever else is true. Refused here with the numbers; the
        // room a download takes is added once Google has said how big it is.
        // Whatever comes of this attempt, the next one starts from what a
        // phone is by default: the first button promises that phone.
        resetCreateChoices()
        let free = EmulatorManager.shared.availableDiskBytes()
        if free < startNeeds {
            presentDiskShortage(action: "Creating this phone and starting it", needed: startNeeds, free: free)
            return
        }

        Task {
            guard await self.obtainAndroid(tag: EmulatorManager.playTag, apiLevel: apiVal, startNeeds: startNeeds,
                                           for: "Creating phone [\(displayName)]…") else { return }
            self.progressMessage = "Creating phone [\(displayName)]…"
            self.progressDetail = ""
            self.progressFraction = nil
            self.isCreating = true
            let ok = await EmulatorManager.shared.createAVD(
                name: id, displayName: displayName, profile: profile, apiLevel: apiVal,
                storageGiB: storageVal
            ) { progress, transient in
                Task { @MainActor in
                    self.log(progress, transient: transient)
                    self.progressDetail = progress
                }
            }

            self.isCreating = false
            if ok {
                self.newName = ""
                self.selectedAVD = id
                await self.loadPhones()
                if first, self.targetPhone == id { self.openAppSource() }
            } else {
                self.presentCreateFailure(displayName: displayName)
            }
        }
    }

    /// Refresh what the create sheet needs to talk about space: which images
    /// are already downloaded and how much room is left. Cheap filesystem
    /// stats, hopped off the main thread.
    func refreshCreatePreflight() {
        let apiVal = newAPILevel
        Task.detached(priority: .userInitiated) {
            // Without the parts every phone needs, nothing counts as downloaded.
            let manager = EmulatorManager.shared
            let installed = manager.emulatorInstalled && FileManager.default.fileExists(atPath: manager.adbPath)
                ? manager.installedImageAPILevels() : []
            let free = EmulatorManager.shared.availableDiskBytes()
            await MainActor.run {
                self.installedImageLevels = installed
                self.freeDiskBytes = free
            }
            // The size comes from Google's list, when it answers.
            let choice = "\(EmulatorManager.playTag) \(apiVal)"
            guard manager.needsDownload(tag: EmulatorManager.playTag, apiLevel: apiVal),
                  case .plan(let plan) = await manager.downloadPlan(tag: EmulatorManager.playTag, apiLevel: apiVal) else { return }
            await MainActor.run { self.plannedDownload = (choice, plan.totalBytes) }
        }
    }

    /// Turn a display name into an AVD id avdmanager accepts, unique against
    /// existing phones (append -2, -3… on collision; never empty).
    private func uniqueAVDID(from displayName: String) -> String {
        var base = sanitizeAVDName(displayName)
        while base.contains("--") { base = base.replacingOccurrences(of: "--", with: "-") }
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: "-._"))
        if base.isEmpty { base = "phone" }
        // Against what is on disk now, the way the disk compares names.
        let taken = EmulatorManager.shared.phoneNameTaken
        if !taken(base) { return base }
        var n = 2
        while taken("\(base)-\(n)") { n += 1 }
        return "\(base)-\(n)"
    }

    /// A create attempt failed — show the real reason (per Phase 4.4) rather
    /// than silently dropping the user back to the list.
    private func presentCreateFailure(displayName: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn't create \(displayName)"
        alert.informativeText = logs.last ?? "The phone couldn't be created. Settings → Advanced → Activity has the details."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// A launch attempt failed or timed out — say why, instead of leaving a
    /// phone that reads "Running" but never shows.
    private func presentLaunchFailure(name: String, reason: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn't start \(name)"
        alert.informativeText = reason
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// Refuse an action we know would run out of space, with the real numbers
    /// and where to look — rather than letting the emulator FATAL windowlessly
    /// or a half-finished download fail deep in the process.
    private func presentDiskShortage(action: String, needed: Int64, free: Int64) {
        let alert = NSAlert()
        alert.messageText = "Not enough free space"
        alert.informativeText = "\(action) needs about \(humanBytes(needed)) free, but this Mac has \(humanBytes(free)) left. Free some space — Settings shows what andross is using — then try again."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
    
    func deleteSelected() {
        guard let name = selectedAVD else { return }
        let shown = displayName(for: name)
        let alert = NSAlert()
        alert.messageText = "Move [\(shown)] to the Trash?"
        alert.informativeText = "This moves the phone and all its data to the Trash. It stays recoverable until you empty the Trash."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            log("Moving [\(shown)] to the Trash…")
            Task.detached(priority: .userInitiated) {
                // Shut down first: a running phone holds its .avd files open, so
                // they can't be trashed cleanly out from under it. Only this
                // phone: another that is on has nothing to do with it.
                if EmulatorManager.shared.runningAVDs().contains(where: { $0.avdName == name }) {
                    await self.stopAndroid()
                }
                let ok = EmulatorManager.shared.deleteAVD(name: name)
                // Read the list back here, synchronously, so the ghost-cache
                // decision sees the truth — refreshAVDs() dispatches and would
                // still report the old, non-empty list this same tick.
                let remaining = EmulatorManager.shared.listAVDs()
                await MainActor.run {
                    self.log(ok ? "Moved [\(name)] to the Trash."
                               : "Couldn't move [\(name)] to the Trash.")
                    if ok { self.forgetProfileNames(phone: name) }
                    self.avds = remaining
                    self.selectedAVD = remaining.first
                    // A deleted phone's apps must not linger on the home grid as
                    // ghosts that boot nothing when tapped. The cache is a single
                    // last-known set, not keyed per phone, so it clears only once
                    // the last phone is gone.
                    if remaining.isEmpty {
                        self.cachedApps = []
                    }
                    self.refreshIdentities()
                }
            }
        }
    }
}

// Configures the borderless window with a transparent background and makes it draggable
struct WindowConfigurator: NSViewRepresentable {
    let width: CGFloat
    let height: CGFloat
    
    func makeNSView(context: Context) -> NSView {
        let view = ConfiguratorNSView()
        view.targetWidth = width
        view.targetHeight = height
        return view
    }
    
    func updateNSView(_ nsView: NSView, context: Context) {
        if let configView = nsView as? ConfiguratorNSView {
            configView.updateWindowSize(width: width, height: height)
        }
    }
}

/// The window's entire visible surface (borderless: this view fills the whole
/// window, edge to edge — there is no separate system-drawn chrome to leak from
/// behind it). It hosts the notch (`ChipBarView`) in a strip across the top; the
/// notch owns its own hover now, so this view no longer tracks the pointer — it
/// used to fade a hover strip in and out, back when the controls were bare dots
/// on the glass instead of a self-contained pill.
private class CustomGlassView: NSVisualEffectView {
    /// Height of the top strip the notch host is pinned to — tall enough for the
    /// idle pill and the expanded bar it grows into.
    static let stripHeight: CGFloat = 64
}

/// Window-sized clip for the chip bar. Only the bar inside it takes the mouse;
/// everywhere else presses fall through to the content below.
private final class ChromeOverlayView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// The hover chip: hand-drawn traffic lights (borderless windows have no
/// real ones — see the Probe 2 note on configureWindow) plus the window
/// controls on the right, rendered directly on the glass, visible only
/// while `chromeHovering`. No pill backdrop: the dots sit straight on the
/// glass, matching the old always-on borderless look, just hover-gated.
/// The chip bar's AppKit host, subclassed so the island's morph can *be* the
/// mode switch (docs/SPEC-touch-first-island.md).
///
/// Idle on the phone screen it hit-tests to nil — every press falls straight
/// through to the streamed screen's touch layer, top edge and dead centre
/// included, so the phone gets the finger and the shade pulls from anywhere.
/// Dwelling the cursor on the notch (~150ms, no button down) blooms the island
/// into the Mac's status bar, at which point it hit-tests normally: drag the
/// bar to move the window, click its controls. Leaving the strip collapses it.
///
/// Hover can't ride SwiftUI's `.onHover` (that respects hit-testing, which idle
/// turns off), so the dwell is read from tracking areas — they're geometry-based
/// and fire regardless of what hitTest returns.
private final class ChipHostView: NSHostingView<ChipBarView> {
    private var notchTracking: NSTrackingArea?
    private var stripTracking: NSTrackingArea?
    private var dwell: DispatchWorkItem?

    private static let dwellDelay: TimeInterval = 0.15
    private let notchWidth: CGFloat = 90
    private let notchHeight: CGFloat = 26
    private let notchTopPad: CGFloat = 18
    private let notchSlop: CGFloat = 6

    required init(rootView: ChipBarView) { super.init(rootView: rootView) }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // Idle on the screen the whole island is transparent to the mouse and the
    // press reaches the touch layer below; home, or once bloomed, it's live.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let model = AppModel.shared
        if model.activeApp == .screen && !model.islandExpanded { return nil }
        return super.hitTest(point)
    }

    /// The notch's rect in this view's coordinates, measured from the top edge
    /// so it holds whichever way `isFlipped` points.
    private var notchRect: CGRect {
        let x = (bounds.width - notchWidth) / 2
        let minY = isFlipped ? notchTopPad : (bounds.height - notchTopPad - notchHeight)
        return CGRect(x: x, y: minY, width: notchWidth, height: notchHeight)
            .insetBy(dx: -notchSlop, dy: -notchSlop)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let notchTracking { removeTrackingArea(notchTracking) }
        if let stripTracking { removeTrackingArea(stripTracking) }
        // Strip: the whole 64pt host; leaving it collapses the bloom. Notch: the
        // fixed sub-rect whose dwell opens it. Enter/exit only — no continuous
        // mouseMoved, so no dependence on the window accepting moved events.
        let strip = NSTrackingArea(rect: bounds,
                                   options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                   owner: self, userInfo: ["zone": "strip"])
        let notch = NSTrackingArea(rect: notchRect,
                                   options: [.mouseEnteredAndExited, .activeAlways],
                                   owner: self, userInfo: ["zone": "notch"])
        addTrackingArea(strip); stripTracking = strip
        addTrackingArea(notch); notchTracking = notch
    }

    override func mouseEntered(with event: NSEvent) {
        guard zone(of: event) == "notch",
              AppModel.shared.activeApp == .screen,   // home stays open on its own
              NSEvent.pressedMouseButtons == 0        // not mid press-drag
        else { return }
        scheduleBloom()
    }

    override func mouseExited(with event: NSEvent) {
        switch zone(of: event) {
        case "notch": dwell?.cancel(); dwell = nil    // left before it bloomed
        case "strip": collapse()                      // left the whole strip
        default: break
        }
    }

    private func zone(of event: NSEvent) -> String? {
        event.trackingArea?.userInfo?["zone"] as? String
    }

    private func scheduleBloom() {
        dwell?.cancel()
        let item = DispatchWorkItem {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                AppModel.shared.islandExpanded = true
            }
        }
        dwell = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dwellDelay, execute: item)
    }

    private func collapse() {
        dwell?.cancel(); dwell = nil
        guard AppModel.shared.islandExpanded else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
            AppModel.shared.islandExpanded = false
        }
    }
}

/// The home screen's notch — the shared `Island` with the home controls on the
/// right (the screen toggle and pop-out, only while a phone is running). Idle it
/// stands in for the old "andross" wordmark; the phone screen wears the very
/// same pill, so the two screens read as one app.
private struct ChipBarView: View {
    @ObservedObject var model = AppModel.shared

    /// On the phone screen the island collapses to a hoverable notch (so it can
    /// clear Android's own status bar) carrying the phone's keys; at home it
    /// stays a full black bar with the home controls. Both live in this one
    /// top-level host — pinned above the streamed screen's touch layer — which
    /// is the whole reason the buttons and the window-drag get the mouse at all.
    /// When the island was a sibling of that touch NSView down in ScreenView's
    /// SwiftUI tree, the NSView swallowed every click before the island saw it.
    private var onScreen: Bool { model.activeApp == .screen }

    private var title: String {
        switch model.activeApp {
        case .profiles: return "Profiles"
        case .devices: return "Phones"
        case .settings: return "Settings"
        case .screen, nil: return "andross"
        }
    }

    var body: some View {
        Island(alwaysExpanded: !onScreen, title: title) {
            if onScreen {
                phoneControls
            } else if model.activeSerial == nil, !model.avds.isEmpty {
                // Phone off but one exists: the island carries the power key.
                powerControl
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .frame(maxHeight: .infinity, alignment: .top)
        // Flush to the window's top edge so the bar reads as the window's own
        // chrome gone black, its corners meeting the 55pt glass rounding.
        .ignoresSafeArea()
    }

    /// Home, phone off: the power key. It lives on the island — andross's
    /// hardware chrome, beside the traffic lights — not as a place in the dock,
    /// because turning the phone on is an action, not somewhere you navigate.
    private var powerControl: some View {
        Button { model.togglePower() } label: {
            Image(systemName: "power")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.androidGreen)
                .frame(width: 20, height: 20)
        }
        .buttonStyle(.plain)
        .help("Turn the phone on")
        .accessibilityLabel("Turn the phone on")
    }

    /// Phone: the ring/silent switch (gain-based mute), Back and Exit.
    /// Home and Recents stay off — the shell *is* the launcher,
    /// so leaving the screen is the ✕, and the phone's own home bar still swipes.
    private var phoneControls: some View {
        HStack(spacing: 8) {
            Button { model.audioMuted.toggle() } label: {
                Image(systemName: model.audioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(model.audioMuted ? Color.slateRed : Color.white.opacity(0.85))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help(model.audioMuted ? "Unmute Phone Audio" : "Mute Phone Audio")
            .accessibilityLabel(model.audioMuted ? "Unmute Phone Audio" : "Mute Phone Audio")

            navKey(icon: "chevron.backward", key: .back, label: "Back")

            Button {
                Composer.shared.forget()
                withAnimation(.easeOut(duration: 0.15)) { model.activeApp = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.slateRed)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain).help("Exit Screen").accessibilityLabel("Exit Screen")
        }
    }

    private func navKey(icon: String, key: EmulatorManager.AndroidKey, label: String) -> some View {
        Button {
            // With the composer open, the first thing these leave is the
            // composer, and Back goes no further than that. Its text goes
            // too: after one of these it would land somewhere else.
            if Composer.shared.isOpen {
                Composer.shared.forget()
                if key == .back { return }
            }
            guard let serial = model.activeSerial else { return }
            Task.detached(priority: .userInitiated) {
                _ = EmulatorManager.shared.inputKey(serial: serial, key: key)
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.85))
                .frame(width: 20, height: 20)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Preset-size list, presented as a popover off the green light — mirrors
/// cubeconjure's LangPicker exactly (plain button + .popover, not SwiftUI's
/// Menu, which collapses its hit area to a point).
///
/// Shared: the green light exists twice now (the chip bar on the home screen,
/// the island over the phone), and a second copy of this list is a second place
/// to forget to add a size to.
struct SizeMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Preset Sizes")
                .font(.system(size: 9)).bold()
                .foregroundStyle(Color.slateTextDim)
                .padding(.horizontal, 4)

            Divider().background(Color.white.opacity(0.1))

            Group {
                sizeMenuButton(title: "Phone (Portrait)", isTablet: false, isLandscape: false)
                sizeMenuButton(title: "Phone (Landscape)", isTablet: false, isLandscape: true)
                sizeMenuButton(title: "Tablet (Portrait)", isTablet: true, isLandscape: false)
                sizeMenuButton(title: "Tablet (Landscape)", isTablet: true, isLandscape: true)
            }
        }
        .padding(6)
        .frame(width: 140)
    }

    private func sizeMenuButton(title: String, isTablet: Bool, isLandscape: Bool) -> some View {
        Button {
            model.setWindowSize(tablet: isTablet, landscape: isLandscape)
            model.sizeMenuVisible = false
        } label: {
            HStack {
                Text(title)
                    .foregroundStyle(Color.white)
                Spacer()
                if model.isTablet == isTablet && model.isLandscape == isLandscape {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.androidGreen)
                }
            }
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

class ConfiguratorNSView: NSView {
    var targetWidth: CGFloat = 0
    var targetHeight: CGFloat = 0
    private var lastFrame: NSRect? = nil
    private var isFirstResize = true
    private var isProgrammaticMove = false
    private var isPositioningScheduled = false
    private var isConfigured = false
    /// Set once the borderless setup has run; sizing before that is only recorded.
    private var isWindowReady = false
    
    private func log(_ msg: String) {
        NSLog("[Andross] %@", msg)
    }
    
    func updateWindowSize(width: CGFloat, height: CGFloat) {
        self.targetWidth = width
        self.targetHeight = height

        guard isWindowReady else { return }
        guard let window = self.window else {
            log("[WARN] updateWindowSize called but self.window is nil!")
            return
        }
        
        let currentSize = window.frame.size

        if isFirstResize {
            if isPositioningScheduled { return }
            isPositioningScheduled = true

            let remember = UserDefaults.standard.bool(forKey: "rememberWindowPosition")
            let hasSavedX = UserDefaults.standard.object(forKey: "windowLastX") != nil
            let hasSavedTopY = UserDefaults.standard.object(forKey: "windowLastTopY") != nil

            var newFrame: NSRect
            if remember && hasSavedX && hasSavedTopY {
                let savedX = UserDefaults.standard.double(forKey: "windowLastX")
                let savedTopY = UserDefaults.standard.double(forKey: "windowLastTopY")
                let newY = savedTopY - height
                let restored = NSRect(x: CGFloat(savedX), y: CGFloat(newY), width: width, height: height)
                // Guard against a saved position that now lands off-screen
                // (display unplugged / resolution change) — otherwise the
                // window restores somewhere the user can't reach it.
                let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
                newFrame = clampedWindowFrame(restored, visibleFrame: visible)
            } else {
                let screen = window.screen ?? NSScreen.main
                let screenFrame = screen?.visibleFrame ?? .zero
                let newX = screenFrame.origin.x + (screenFrame.size.width - width) / 2
                let newY = screenFrame.origin.y + (screenFrame.size.height - height) / 2
                newFrame = NSRect(x: newX, y: newY, width: width, height: height)
            }
            
            self.lastFrame = newFrame
            // Hold on to the window from here rather than re-reading self.window
            // inside the block: if this view happens to be detached when it runs,
            // bailing out leaves the window at alpha 0 for good, since nothing
            // schedules the reveal twice.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self = self, let window = window else { return }
                self.isProgrammaticMove = true
                window.setFrame(newFrame, display: true, animate: false)
                self.lastFrame = newFrame
                
                // Smoothly fade in the window once it's correctly resized and positioned.
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.15
                    window.animator().alphaValue = 1.0
                }
                
                // Delay disabling first resize protection to allow startup layout passes to settle.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.isFirstResize = false
                }
                
                DispatchQueue.main.async { [weak self] in
                    self?.isProgrammaticMove = false
                }
            }
            return
        }
        
        if currentSize.width != width || currentSize.height != height {
            let oldFrame = window.frame
            // Lock top-left corner during size changes!
            let newY = oldFrame.origin.y + (oldFrame.size.height - height)
            let newFrame = NSRect(x: oldFrame.origin.x, y: newY, width: width, height: height)

            self.lastFrame = newFrame
            self.isProgrammaticMove = true
            window.setFrame(newFrame, display: true, animate: false)
            DispatchQueue.main.async { [weak self] in
                self?.isProgrammaticMove = false
                self?.fitContent()
            }
        }
    }

    /// SwiftUI resizes this window too, in the same turn. When both do, the
    /// content view's autoresizing applies the change twice and it ends up
    /// narrower than the window, off centre, with bare glass beside it.
    private func fitContent() {
        guard let content = window?.contentView, let frameView = content.superview,
              content.frame != frameView.bounds else { return }
        content.frame = frameView.bounds
    }
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window = self.window else { return }
        
        if isConfigured { return }
        isConfigured = true

        // Hide the window until it's sized and positioned, to avoid a flash.
        window.alphaValue = 0.0

        // This callback runs while SwiftUI is still installing its content view.
        // Going borderless swaps the window's frame view, and on macOS 27 doing
        // that mid-install loses the content altogether — so everything that
        // reshapes the window waits one turn, until the install has finished.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            self.setUpWindow(window)
        }
    }

    private func setUpWindow(_ window: NSWindow) {
        configureWindow(initial: true)
        installChrome(in: window)
        isWindowReady = true

        // Register notifications and store initial frame
        self.lastFrame = window.frame
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowDidMove),
            name: NSWindow.didMoveNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowDidResize),
            name: NSWindow.didResizeNotification,
            object: window
        )
        for (name, action) in [(NSWindow.willMiniaturizeNotification, #selector(handleWindowWillMiniaturize)),
                               (NSWindow.didDeminiaturizeNotification, #selector(handleWindowDidDeminiaturize))] {
            NotificationCenter.default.addObserver(self, selector: action, name: name, object: window)
        }
        
        // Ensure positioning and size are updated immediately when the window is available
        updateWindowSize(width: targetWidth, height: targetHeight)
    }

    /// Glass underneath, SwiftUI's own content view in the middle, chip bar on
    /// top — all siblings under the window's frame view.
    ///
    /// The glass used to *be* the content view, with SwiftUI's view re-parented
    /// inside it. On macOS 27 SwiftUI hosts the scene through
    /// window.contentViewController, and replacing contentView drops that
    /// controller and the whole interface with it: a window with a chip bar and
    /// nothing else. So SwiftUI's content view stays exactly where it was put.
    private func installChrome(in window: NSWindow) {
        guard let content = window.contentView,
              let frameView = content.superview,
              !frameView.subviews.contains(where: { $0 is CustomGlassView }) else {
            return
        }

        let glassView = CustomGlassView()
        glassView.material = .hudWindow // Dark elegant frosted glass blur
        glassView.blendingMode = .behindWindow
        glassView.state = .active
        glassView.wantsLayer = true

        // Apply maskImage for perfect rounding of the visual effect material
        let radius: CGFloat = 55
        let maskSize = NSSize(width: radius * 2, height: radius * 2)
        let maskImg = NSImage(size: maskSize, flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        maskImg.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        maskImg.resizingMode = .stretch
        glassView.maskImage = maskImg

        glassView.layer?.cornerRadius = radius
        glassView.layer?.cornerCurve = .continuous
        glassView.layer?.masksToBounds = true
        glassView.layer?.borderWidth = 1.5
        glassView.layer?.borderColor = NSColor(white: 1.0, alpha: 0.12).cgColor

        frameView.addSubview(glassView, positioned: .below, relativeTo: content)
        glassView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            glassView.leadingAnchor.constraint(equalTo: frameView.leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: frameView.trailingAnchor),
            glassView.topAnchor.constraint(equalTo: frameView.topAnchor),
            glassView.bottomAnchor.constraint(equalTo: frameView.bottomAnchor)
        ])

        // The content is no longer inside the glass, so it needs the same
        // rounding of its own or its square corners would show.
        content.wantsLayer = true
        content.layer?.cornerRadius = radius
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true

        // Chip bar (traffic lights + window controls), overlaid on the top
        // strip of the glass — on top of the regular SwiftUI content,
        // exactly where the old hand-drawn dots used to sit.
        let chipHost = ChipHostView(rootView: ChipBarView())
        chipHost.sizingOptions = []
        // The bar draws square, and at 64pt it is too short to carry the full
        // 55pt continuous corner itself — so a window-sized layer clips it.
        let overlay = ChromeOverlayView()
        overlay.wantsLayer = true
        overlay.layer?.cornerRadius = radius
        overlay.layer?.cornerCurve = .continuous
        overlay.layer?.masksToBounds = true
        frameView.addSubview(overlay, positioned: .above, relativeTo: content)
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(chipHost)
        chipHost.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: frameView.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: frameView.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: frameView.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: frameView.bottomAnchor),
            chipHost.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
            chipHost.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
            chipHost.topAnchor.constraint(equalTo: overlay.topAnchor),
            chipHost.heightAnchor.constraint(equalToConstant: CustomGlassView.stripHeight)
        ])

        // Hide the system's own background effect views; ours stays.
        clearBackgrounds()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    @objc private func handleWindowDidResize(_ notification: Notification) {
        guard let window = self.window,
              let lastFrame = self.lastFrame else { return }
        
        let newFrame = window.frame
        if isFirstResize {
            self.lastFrame = newFrame
            return
        }
        
        if newFrame.size != lastFrame.size {
            let oldTopLeftY = lastFrame.origin.y + lastFrame.size.height
            let adjustedY = oldTopLeftY - newFrame.size.height
            let adjustedFrame = NSRect(
                x: lastFrame.origin.x,
                y: adjustedY,
                width: newFrame.size.width,
                height: newFrame.size.height
            )
            self.lastFrame = adjustedFrame
            window.setFrame(adjustedFrame, display: true, animate: false)
        } else {
            self.lastFrame = newFrame
        }
        saveWindowPositionIfNeeded()
    }
    
    @objc private func handleWindowWillMiniaturize(_ notification: Notification) {
        AppModel.shared.windowWillDisappear()
    }

    @objc private func handleWindowDidDeminiaturize(_ notification: Notification) {
        AppModel.shared.windowDidReturn()
    }

    @objc private func handleWindowDidMove(_ notification: Notification) {
        if let window = self.window {
            self.lastFrame = window.frame
            saveWindowPositionIfNeeded()
        }
    }
    
    private func saveWindowPositionIfNeeded() {
        guard let window = self.window, !isFirstResize, !isProgrammaticMove else { return }
        guard UserDefaults.standard.bool(forKey: "rememberWindowPosition") else { return }
        let frame = window.frame
        let topY = frame.origin.y + frame.size.height
        UserDefaults.standard.set(Double(frame.origin.x), forKey: "windowLastX")
        UserDefaults.standard.set(Double(topY), forKey: "windowLastTopY")
    }

    override func layout() {
        super.layout()
        configureWindow(initial: false)
        clearBackgrounds()
    }
    
    override func updateLayer() {
        super.updateLayer()
        configureWindow(initial: false)
        clearBackgrounds()
    }
    
    private func clearBackgrounds() {
        guard let window = self.window,
              let rootView = window.contentView?.superview else { return }
        
        let contentView = window.contentView
        
        // Ensure the window background properties are always clear
        window.backgroundColor = .clear
        window.isOpaque = false
        
        // 1. Hide the window's own native visual effect views (siblings of contentView under rootView)
        for subview in rootView.subviews {
            if subview !== contentView && !(subview is CustomGlassView) {
                let className = String(describing: type(of: subview))
                if subview is NSVisualEffectView || className.contains("VisualEffectView") {
                    subview.isHidden = true
                    subview.alphaValue = 0.0
                }
            }
        }
        
        // 2. Clear background layers of other non-material layout views inside contentView
        func clearContainers(_ view: NSView) {
            let className = String(describing: type(of: view))
            let isVisualEffect = view is NSVisualEffectView || className.contains("VisualEffectView")
            
            if !isVisualEffect && view !== rootView && view !== contentView {
                view.wantsLayer = true
                view.layer?.backgroundColor = NSColor.clear.cgColor
            }
            
            for subview in view.subviews {
                clearContainers(subview)
            }
        }
        
        if let contentView = contentView {
            clearContainers(contentView)
        }
        
        window.invalidateShadow()
    }
    
    private func configureWindow(initial: Bool) {
        guard let window = self.window else { return }
        // The island's window controls need this exact window — the same reason
        // the chip bar captures it rather than reaching for NSApp.keyWindow,
        // which was not to be counted on here: AppKit will not make a
        // borderless window key when asked to (finding 39 in
        // docs/SPEC-apps-first.md, and KeyWindow below for what changed).
        AppModel.shared.mainWindow = window
        if initial {
            // Borderless: the window contributes zero system-drawn pixels
            // (no NSThemeFrame chrome, no macOS 26 glass backplate), so
            // there's nothing for our own rounded glass content to leak
            // out from underneath. .miniaturizable/.closable still let
            // window.miniaturize(_:)/performClose(_:) work correctly even
            // without .titled — verified directly (AXMinimized flips true).
            // Real standardWindowButton(_:for:) factory widgets were tried
            // first and rejected: outside their real titlebar slot they
            // render as plain black dots and don't respond to clicks (even
            // AX-driven presses) — dead weight pretending to be chrome.
            // Hand-drawn dots + explicit actions are what actually work.
            window.styleMask = [.borderless, .resizable, .miniaturizable, .closable]
            // Borderless also means AppKit will not make the window key when
            // asked to, and then nothing typed arrives: see KeyWindow.
            KeyWindow.allow(window)
            // The app is hard dark-themed (preferredColorScheme(.dark)); pin
            // the window appearance so AppKit-side chrome — the glass
            // material — renders dark too.
            window.appearance = NSAppearance(named: .darkAqua)
            window.collectionBehavior = [.managed]
            window.isMovableByWindowBackground = true
            window.hasShadow = true
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isRestorable = false
            window.identifier = nil
            window.restorationClass = nil
            window.center() // Center on screen on first load
        }
        
        window.backgroundColor = .clear
        window.isOpaque = false
        window.invalidateShadow()
    }
}

struct ContentView: View {
    // The shared instance — the app delegate routes Finder-opened APKs here.
    @StateObject private var model = AppModel.shared
    @State private var showCreateSheet = false
    @State private var showAdvancedCreate = false
    @State private var dockHovering = false
    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // Desktop Content Area
                VStack(spacing: 0) {
                    // A band of top chrome that leaves room for the notch pill
                    // (ChipBarView) riding above it, and carrying the title. The
                    // embedded screen skips the band entirely; every point here
                    // is a point it would shrink by.
                    if model.activeApp != .screen {
                        Color.clear.frame(height: CustomGlassView.stripHeight)
                    }

                    // Main Content Canvas
                    if let activeApp = model.activeApp {
                        if activeApp == .screen {
                            // The embedded screen handles its own gestures —
                            // no ScrollView, it would swallow drags.
                            ScreenAppView(model: model)
                        } else {
                            ScrollView {
                                appContentView(activeApp)
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 16)
                            }
                            // No bar, as on home: one that takes up room
                            // leaves the page off centre.
                            .scrollIndicators(.never)
                            .background(Color.clear)
                        }
                    } else {
                        // Home: the user's own Android apps, like a real phone.
                        // Tiles persist while the phone is off — tapping one
                        // boots it and launches the app.
                        VStack(spacing: 0) {
                            if model.boot == nil, let status = homeStatus {
                                Text(status)
                                    .font(.caption2)
                                    .foregroundStyle(Color.slateTextDim)
                                    .padding(.top, 12)
                            }

                            if let boot = model.boot {
                                BootStageView(run: boot)
                            } else if model.homeApps.isEmpty, model.activeSerial == nil, model.avds.isEmpty {
                                Spacer()
                                // Until the first look at what exists, nothing:
                                // neither "none" nor "no apps" is known yet.
                                if model.phonesLoaded {
                                    HelloCard(note: helloNote, tight: createSpaceTight,
                                              start: { model.getStarted() },
                                              options: { showCreateSheet = true })
                                        .padding(.horizontal, 24)
                                        .onAppear { model.refreshCreatePreflight() }
                                }
                                Spacer()
                            } else if model.homeApps.isEmpty, model.shelves.count <= 1 {
                                Spacer()
                                noAppsYet
                                Spacer()
                            } else {
                                // No bar: one that takes up room would
                                // push the apps off the dock's columns.
                                ScrollView {
                                    VStack(spacing: 24) {
                                        ForEach(model.shelves) { shelf in
                                            shelfView(shelf)
                                        }
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.top, 18)
                                    .padding(.bottom, 8)
                                }
                                .scrollIndicators(.never)
                            }

                            // Dock: four steady tiles, and only what is reached
                            // for daily. Upkeep lives in Settings. Labels reveal
                            // on hover.
                            HStack(spacing: HomeGrid.gap(landscape: model.isLandscape)) {
                                dockIcon(title: "Android", icon: "iphone", showLabel: dockHovering) {
                                    model.openPhone()
                                }
                                .disabled(model.boot != nil || model.stopping)
                                dockIcon(title: "Profiles", icon: "person.2", showLabel: dockHovering) {
                                    withAnimation(.easeIn(duration: 0.15)) { model.activeApp = .profiles }
                                }
                                let source = model.appSource
                                dockIcon(title: source.packageName.map(AppCatalog.displayName) ?? "Add App",
                                         icon: source == .files ? "plus.app" : "bag", showLabel: dockHovering) {
                                    model.openAppSource()
                                }
                                .disabled(model.boot != nil)
                                dockIcon(title: "Settings", icon: "gearshape", showLabel: dockHovering) {
                                    withAnimation(.easeIn(duration: 0.15)) { model.activeApp = .settings }
                                }
                            }
                            .padding(HomeGrid.dockInset)
                            .liquidGlassBackground(cornerRadius: HomeGrid.corner + HomeGrid.dockInset)
                            .padding(.bottom, HomeGrid.dockFoot)
                            .padding(.top, 6)
                            .onHover { hovering in
                                withAnimation(.easeOut(duration: 0.16)) {
                                    dockHovering = hovering
                                }
                            }
                        }
                        .background(Color.clear)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                
                // Bottom Android Gesture Navigation Bar Pill — a real Button so
                // it always wins hit-testing against window-background dragging.
                // Skipped for the embedded screen: the phone streams its own
                // gesture bar, so ours would be a second one stacked under it,
                // and the screen's floating pill already carries Back/Home/Exit.
                if model.activeApp != nil && model.activeApp != .screen {
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            model.activeApp = nil
                        }
                    } label: {
                        Capsule()
                            .fill(Color.white.opacity(0.35))
                            .frame(width: 80, height: 4)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // Esc leaves a page, as it leaves a sheet (see
                    // escapePage). A button of its own, never seen: a click
                    // on the pill always leaves.
                    .background {
                        Button("") { model.escapePage() }
                            .keyboardShortcut(.cancelAction)
                            .opacity(0)
                            .frame(width: 0, height: 0)
                            .accessibilityHidden(true)
                    }
                    .accessibilityLabel("Home")
                    .help("Back to home screen")
                }
            }
            .frame(width: model.currentWidth, height: model.currentHeight)
            // Enough slate to give the text a consistent ground — the old 0.2
            // let the desktop bleed through and washed it to mud — but not so
            // much that it turns the liquid glass into a flat black brick. The
            // frosted material still reads through; the tint just anchors it.
            .background(Color.slateDeep.opacity(0.45))
            .background(WindowConfigurator(width: model.currentWidth, height: model.currentHeight)) // Apply NSWindow configurations
            
            // Overlay 2: Progress indicators for background tasks
            if model.isCreating {
                VStack(spacing: 16) {
                    // A bar while there is something to count, a spinner otherwise.
                    if let fraction = model.progressFraction {
                        ProgressView(value: min(max(fraction, 0), 1))
                            .tint(.androidGreen)
                            .frame(width: min(240, model.currentWidth - 80))
                    } else {
                        ProgressView()
                            .controlSize(.large)
                    }
                    Text(model.progressMessage)
                        .font(.subheadline).bold()
                        .foregroundStyle(Color.androidGreen)
                    // One sentence about now. The record of everything is in
                    // Settings → Advanced → Activity.
                    Text(model.progressDetail.isEmpty ? " " : model.progressDetail)
                        .font(.footnote)
                        .foregroundStyle(Color.slateTextDim)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .frame(width: model.currentWidth, height: model.currentHeight)
                .background(.ultraThinMaterial)
                .background(Color.black.opacity(0.65))
            }
        }
        // The whole window is an APK drop target, on every screen.
        .onDrop(of: [.fileURL], isTargeted: $model.isDragging) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                Task { @MainActor in
                    if let url, url.pathExtension.lowercased() == "apk" {
                        model.installAPK(at: url)
                    } else {
                        model.log("That isn't an Android app file (.apk).")
                    }
                }
            }
            return true
        }
        .overlay {
            if model.isDragging {
                VStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.androidGreen)
                    Text("Drop to install")
                        .font(.subheadline).bold()
                        .foregroundStyle(Color.androidGreen)
                }
                .frame(width: model.currentWidth - 24, height: model.currentHeight - 24)
                .background(Color.slateDeep.opacity(0.72))
                .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 44, style: .continuous)
                        .stroke(Color.androidGreen, style: StrokeStyle(lineWidth: 2, dash: [6]))
                )
                .allowsHitTesting(false)
            }
        }
        // Create Device Sheet
        .sheet(isPresented: $showCreateSheet) {
            VStack(spacing: 16) {
                Text("Create a phone").font(.headline)

                // Free text — spaces, CJK, an email, anything. This is the
                // phone's display name; a clean AVD id is derived from it at
                // create time, so the name can no longer make creation fail.
                TextField("Name this phone", text: $model.newName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)

                // One-tap by default: a name is all it takes — sensible
                // defaults (Google Play, phone portrait, Android \(EmulatorManager.defaultAPILevel))
                // handle the rest. Everything tweakable hides in Advanced.
                DisclosureGroup(isExpanded: $showAdvancedCreate) {
                    VStack(spacing: 12) {
                        Picker("Size", selection: $model.newProfile) {
                            Text("Phone (Portrait)").tag(1)
                            Text("Phone (Landscape)").tag(2)
                            Text("Tablet (Portrait)").tag(3)
                            Text("Tablet (Landscape)").tag(4)
                        }
                        Picker("Android", selection: $model.newAPILevel) {
                            ForEach(EmulatorManager.supportedAPILevels, id: \.self) { level in
                                Text(AppCatalog.androidVersionName(apiLevel: level)).tag(level)
                            }
                        }
                        Picker("Storage", selection: $model.newStorageGiB) {
                            ForEach(EmulatorManager.storageChoicesGiB, id: \.self) { size in
                                Text("\(size) GB").tag(size)
                            }
                        }
                        .help("How much the phone can hold. It can't be changed once the phone is made.")
                    }
                    .padding(.top, 8)
                } label: {
                    Text("Advanced").font(.callout).foregroundStyle(Color.slateTextDim)
                }
                .frame(width: 260)

                // What creating this will cost in space, and whether there's
                // room — shown before the download starts, not after it fails.
                Label(createSpaceHint, systemImage: createSpaceTight ? "exclamationmark.triangle.fill" : "internaldrive")
                    .font(.caption)
                    .foregroundStyle(createSpaceTight ? Color.slateRed : Color.slateTextDim)
                    .frame(width: 260, alignment: .leading)

                HStack(spacing: 12) {
                    Button("Cancel") {
                        showCreateSheet = false
                        showAdvancedCreate = false
                        model.newName = ""
                        model.resetCreateChoices()
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)

                    Button("Create") {
                        showCreateSheet = false
                        showAdvancedCreate = false
                        model.createNewPhone()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.androidGreen)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 300)
            .onAppear {
                model.refreshCreatePreflight()
                // The first one needs no thought; a second is told apart by name.
                if model.avds.isEmpty, model.newName.isEmpty { model.newName = "Android" }
            }
            .onChange(of: model.newAPILevel) { _ in model.refreshCreatePreflight() }
        }
        .background(Color.clear)
    }

    /// What the phone behind the apps is doing, said only when it matters:
    /// that it is off, or which one it is when there are several.
    private var homeStatus: String? {
        let several = model.avds.count > 1
        if model.stopping { return "Android is turning off…" }
        if model.activeSerial != nil { return several ? model.activeDisplayName : nil }
        guard !model.homeApps.isEmpty else { return nil }
        let name = several ? model.targetPhone.map(model.displayName) : nil
        return "\(name ?? "Android") is off — click an app to start it."
    }

    private var noAppsYet: some View {
        VStack(spacing: 10) {
            Image(systemName: "bag")
                .font(.system(size: 28))
                .foregroundStyle(Color.slateTextDim)
            Text("No apps yet.")
                .font(.caption)
                .foregroundStyle(Color.slateTextDim)
            if let store = model.appSource.packageName {
                Button("Open \(AppCatalog.displayName(for: store))") { model.openAppSource() }
                    .buttonStyle(.bordered)
                    .tint(.androidGreen)
                    .controlSize(.small)
                    .disabled(model.boot != nil)
            } else {
                Text("Drop an .apk file anywhere in this window —\nandross takes care of the rest.")
                    .font(.system(size: 10))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.slateTextDim.opacity(0.8))
            }
        }
    }

    /// One profile's apps under its name. A lone profile has no name to show.
    @ViewBuilder
    private func shelfView(_ shelf: ProfileShelf) -> some View {
        let offered = model.activeSerial != nil ? appsToAdd(to: shelf.userId, apps: model.homeApps) : []
        // The dock's own columns, continued upwards: an app sits exactly
        // above a dock tile, as on an iPhone.
        let pitch = HomeGrid.pitch(landscape: model.isLandscape)
        let columns = HomeGrid.columns(landscape: model.isLandscape)
        // The grid's width, and how far an icon sits inside its cell: the name
        // starts where the first icon does and "+" ends where the last one does.
        let gridWidth = CGFloat(columns) * pitch
        let inset: CGFloat = (pitch - HomeGrid.tile) / 2
        VStack(alignment: .leading, spacing: 12) {
            if let name = shelf.name {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.slateTextDim)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    if !offered.isEmpty {
                        Button { model.addingToProfile = shelf.userId } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color.androidGreen)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, -6)
                        .help("Add an app another profile has. It gets its own login here.")
                        .accessibilityLabel("Add an app to \(name)")
                        .popover(isPresented: Binding(get: { model.addingToProfile == shelf.userId },
                                                      set: { if !$0 { model.addingToProfile = nil } }),
                                 arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Add to \(name)")
                                    .font(.system(size: 9)).bold()
                                    .foregroundStyle(Color.slateTextDim)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6).padding(.bottom, 4)
                                ForEach(offered, id: \.self) { package in
                                    Button {
                                        model.addingToProfile = nil
                                        model.cloneApp(packageName: package, toUser: shelf.userId)
                                    } label: {
                                        Text(AppCatalog.displayName(for: package))
                                            .font(.caption)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 6).padding(.vertical, 4)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(6)
                            .frame(width: 180)
                        }
                    }
                }
                .padding(.horizontal, inset)
            }
            if shelf.apps.isEmpty {
                Text(offered.isEmpty ? "No apps here yet." : "No apps here yet. Use + to add one another profile has.")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.slateTextDim.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, inset)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(pitch), spacing: 0), count: columns), spacing: 20) {
                    ForEach(shelf.apps) { app in
                        androidAppIcon(app, dimmed: model.activeSerial == nil) {
                            if model.activeSerial != nil {
                                model.launchApp(app)
                            } else {
                                model.bootAndLaunch(app)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: gridWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    /// The chosen Android version's image isn't on disk yet — creating it pulls
    /// a multi-GB download.
    private var createNeedsDownload: Bool {
        !model.installedImageLevels.contains(model.newAPILevel)
    }

    /// What Google's list says this choice downloads, if it has answered for it.
    private var createDownloadBytes: Int64? {
        guard let planned = model.plannedDownload,
              planned.choice == "\(EmulatorManager.playTag) \(model.newAPILevel)" else { return nil }
        return planned.bytes
    }

    /// Free space this create needs: room for what is downloaded, and for
    /// the phone's first start.
    private var createSpaceNeeded: Int64 {
        (createNeedsDownload ? (createDownloadBytes ?? 0) * 22 / 10 : 0)
            + EmulatorManager.firstStartFreeBytes(storageGiB: model.newStorageGiB)
    }

    /// One line on what creating this phone costs and whether there's room.
    private var createSpaceHint: String {
        let free = model.freeDiskBytes == .max ? "" : " · \(humanBytes(model.freeDiskBytes)) free"
        let needs = "needs \(humanBytes(createSpaceNeeded)) free to start"
        guard createNeedsDownload else { return "Already downloaded, \(needs)\(free)" }
        guard let bytes = createDownloadBytes else { return "Downloads Android from Google, \(needs)\(free)" }
        return "Downloads \(humanBytes(bytes)), \(needs)\(free)"
    }

    /// The same, for somebody who has not met a phone yet.
    private var helloNote: String {
        let room = model.freeDiskBytes == .max ? "Needs \(humanBytes(createSpaceNeeded)) free."
            : "Needs \(humanBytes(createSpaceNeeded)) free; this Mac has \(humanBytes(model.freeDiskBytes))."
        guard createNeedsDownload else { return "Android is already on this Mac. \(room)" }
        guard let bytes = createDownloadBytes else { return "Downloads Android from Google the first time." }
        return "Downloads \(humanBytes(bytes)) of Android from Google. \(room)"
    }

    /// True when free space is below what this create would need — the hint
    /// turns red and Create will refuse with the real numbers.
    private var createSpaceTight: Bool {
        model.freeDiskBytes < createSpaceNeeded
    }
    
    @ViewBuilder
    private func appContentView(_ app: AppModel.ActiveApp) -> some View {
        switch app {
        case .profiles:
            ProfilesAppView(model: model)
        case .devices:
            DevicesAppView(model: model, showCreateSheet: $showCreateSheet)
        case .settings:
            SettingsAppView(model: model)
        case .screen:
            ScreenAppView(model: model)
        }
    }
    
    /// Dock icon. Labels are hidden until the pointer hovers over the dock.
    private func dockIcon(title: String, icon: String, tint: Color = .androidGreen,
                          showLabel: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 24))
                    .foregroundStyle(tint)
                    .frame(width: HomeGrid.tile, height: HomeGrid.tile)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: HomeGrid.corner, style: .continuous))

                if showLabel {
                    Text(title)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.8))
                        .transition(.opacity)
                }
            }
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private static let avatarPalette: [Color] = [
        Color(hex: 0x3DDC84), Color(hex: 0x37B9C5), Color(hex: 0x5E9CF2),
        Color(hex: 0xB387F0), Color(hex: 0xE8A06A), Color(hex: 0xE87C9A),
    ]

    /// Home-screen icon for an installed Android app: its own icon, or its
    /// initial until that is known, and its name.
    /// `dimmed` marks tiles shown while the phone is off; `busy` shows the
    /// boot-in-progress spinner.
    private func androidAppIcon(_ app: HomeApp, dimmed: Bool = false,
                                action: @escaping () -> Void) -> some View {
        let name = AppCatalog.displayName(for: app.packageName)
        let color = Self.avatarPalette[abs(app.packageName.hashValue) % Self.avatarPalette.count]
        return Button(action: action) {
            VStack(spacing: 7) {
                Group {
                    if let icon = model.icon(for: app.packageName) {
                        Image(nsImage: icon).resizable().interpolation(.high)
                    } else {
                        Text(String(name.prefix(1)).uppercased())
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.slateDeep)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(
                                LinearGradient(colors: [color, color.opacity(0.72)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
                            )
                    }
                }
                .frame(width: HomeGrid.tile, height: HomeGrid.tile)
                .clipShape(RoundedRectangle(cornerRadius: HomeGrid.corner, style: .continuous))
                .opacity(dimmed ? 0.55 : 1)

                Text(name)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(Color.white.opacity(dimmed ? 0.6 : 0.9))
                    .frame(maxWidth: HomeGrid.pitch(landscape: model.isLandscape) - 4)

            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .buttonStyle(.plain)
        // What a Mac expects under a right click.
        .contextMenu {
            Button("Open", action: action)
            Divider()
            // Android does the removing, so it has to be on.
            Button("Remove…", role: .destructive) { model.removeApp(app) }
                .disabled(model.activeSerial == nil || model.boot != nil || model.stopping)
        }
        .help(app.profileName.map { "\(name) · \($0)" } ?? name)
        .accessibilityLabel(app.profileName.map { "\(name), \($0)" } ?? name)
    }
}

/// One set of measures for the home screen and the dock under it, so that
/// neither can be changed without the other: a tile is the same size in
/// both, and the home screen's columns are the dock's.
enum HomeGrid {
    static let tile: CGFloat = 58
    static let corner: CGFloat = 14
    /// Between two tiles.
    static func gap(landscape: Bool) -> CGFloat { landscape ? 40 : 16 }
    /// From one tile's edge to the next one's.
    static func pitch(landscape: Bool) -> CGFloat { tile + gap(landscape: landscape) }
    /// Round the tiles in the dock, the same on all four sides: it was 20 at
    /// the sides and 12 above and below, and the dock looked pinched. The
    /// space between two tiles (upright), so that the dock's own corner,
    /// a tile's corner plus this, turns about the same centre as the tile's.
    static let dockInset: CGFloat = 16
    /// Under the dock: what is left beside it in the upright window, which
    /// is 360 wide (four tiles, three gaps and two insets are 312). It was
    /// 20. With the dock's corner of 30 it also comes within a point of the
    /// window's own, 55.
    static let dockFoot: CGFloat = 24
    /// The dock has four; a wide window fits one more on each side of them.
    static func columns(landscape: Bool) -> Int { landscape ? 6 : 4 }
}

// APP VIEW 1: Devices app
struct DevicesAppView: View {
    @ObservedObject var model: AppModel
    @Binding var showCreateSheet: Bool
    /// The phone whose name is being typed, and what has been typed.
    @State private var renaming: String? = nil
    @State private var draft = ""

    private func commitName() {
        if let id = renaming { model.renamePhone(id, to: draft) }
        renaming = nil
    }
    
    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Phones")
                    .font(.subheadline).bold()
                Spacer()
                Button {
                    showCreateSheet = true
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .tint(.androidGreen)
                .controlSize(.small)
            }

            if model.avds.isEmpty {
                Text("No phones yet.")
                    .font(.caption)
                    .foregroundStyle(Color.slateTextDim)
                    .padding(.vertical, 12)
            } else {
                ForEach(model.avds, id: \.self) { name in
                    let isRunning = model.runningAVDNames.contains(name)
                    HStack {
                        Image(systemName: "iphone")
                            .foregroundStyle(isRunning ? Color.androidGreen : Color.slateTextDim)
                        if renaming == name {
                            TextField("Name", text: $draft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(commitName)
                            Button("Done", action: commitName)
                                .controlSize(.small)
                        } else {
                            Text(model.displayName(for: name))
                                .font(.body)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Button {
                                commitName()
                                draft = model.displayName(for: name)
                                renaming = name
                            } label: {
                                Image(systemName: "pencil").frame(width: 22, height: 22).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.slateTextDim)
                            .help("Rename")
                            .accessibilityLabel("Rename \(model.displayName(for: name))")
                            Spacer()

                            if isRunning {
                                // The pill is the way back into a running phone —
                                // tap it to open the screen instead of hunting for
                                // the toolbar button.
                                Button {
                                    model.showRunningPhone(name)
                                } label: {
                                    HStack(spacing: 3) {
                                        Text("Running").font(.caption2).bold()
                                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                                    }
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.androidGreen.opacity(0.2))
                                    .foregroundStyle(Color.androidGreen)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                                .buttonStyle(.plain)
                                .help("Show this phone's screen")
                            } else if model.boot?.avdName == name {
                                Button("Starting…") {
                                    withAnimation(.easeOut(duration: 0.15)) { model.activeApp = nil }
                                }
                                .font(.caption)
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.slateTextDim)
                                .help("Show how it's going")
                            } else {
                                // Launch button
                                Button {
                                    model.launchPhone(name)
                                } label: {
                                    Text("Launch")
                                        .font(.caption).bold()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                // One phone at a time: everything follows the one that is on.
                                .disabled(model.boot != nil || model.stopping || !model.runningAVDNames.isEmpty)
                                .help(model.runningAVDNames.isEmpty ? "Start this phone" : "Shut down the running phone first")
                            }

                            // A running phone can be turned off; one that is off
                            // can be deleted.
                            if isRunning {
                                Button { model.shutDownPhone() } label: {
                                    Image(systemName: "power").foregroundStyle(Color.slateRed)
                                }
                                .buttonStyle(.plain)
                                .disabled(model.boot != nil)
                                .help("Shut down — it keeps its apps and data")
                                .accessibilityLabel("Shut Down")
                            } else {
                                Button {
                                    model.selectedAVD = name
                                    model.deleteSelected()
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(Color.slateRed)
                                }
                                .buttonStyle(.plain)
                                .disabled(model.boot != nil)
                                .help("Delete this phone")
                                .accessibilityLabel("Delete")
                            }
                        }
                    }
                    .padding(.horizontal, SettingsMetrics.inset)
                    .padding(.vertical, 10)
                    .groupedPanel()
                }
            }

        }
        // Esc is the edit's while a name is being edited (see escapePage).
        .onChange(of: renaming) { model.editingName = $0 != nil }
        .onChange(of: model.editsDropped) { _ in renaming = nil }
        // The phone being renamed can go while its name is open.
        .onChange(of: model.avds) { names in
            if let name = renaming, !names.contains(name) { renaming = nil }
        }
        .onDisappear { model.editingName = false }
    }
}

/// What andross is, and the one way in. Shown on home while there is no
/// Android to show apps from.
struct HelloCard: View {
    /// What starting costs, in the numbers known so far.
    let note: String
    let tight: Bool
    let start: () -> Void
    /// The same with choices: another Android, a tablet, more storage.
    let options: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 42, weight: .thin))
                .foregroundStyle(Color.androidGreen)
            VStack(spacing: 6) {
                Text("Android apps, on your Mac")
                    .font(.headline).foregroundStyle(.white)
                Text("For the apps that have no Mac version. andross runs them here and shows their notifications, so they can stay off your phone.")
                    .font(.callout)
                    .foregroundStyle(Color.slateTextDim)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: start) {
                Text("Get Started")
                    .font(.callout).bold()
                    .padding(.horizontal, 10).padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent)
            .tint(.androidGreen)
            .controlSize(.large)
            Text(note)
                .font(.caption).foregroundStyle(tight ? Color.slateRed : Color.slateTextDim)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("More Options…", action: options)
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Color.androidGreen)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Profiles: whose copy of an app this is. Each has its own logins; the same
/// app can live in several.
struct ProfilesAppView: View {
    @ObservedObject var model: AppModel
    @State private var newName = ""
    @State private var renaming: Int? = nil
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Each profile has its own logins. The same app can live in more than one, signed in differently in each.")
                .font(.footnote)
                .foregroundStyle(Color.slateTextDim)
                .fixedSize(horizontal: false, vertical: true)

            if model.activeSerial == nil {
                off
            } else {
                ForEach(model.identities) { user in
                    row(user)
                }

                if model.identities.count >= 2 {
                    // Android runs one profile beside the first, and andross
                    // makes no other kind.
                    Text("A phone has two profiles. Another phone has its own: Settings → Advanced → Phones.")
                        .font(.footnote)
                        .foregroundStyle(Color.slateTextDim)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Add a profile")
                        .font(.caption).bold()
                    HStack(spacing: 8) {
                        TextField("Name, such as Work", text: $newName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(add)
                        Button(action: add) {
                            Text("Add").bold()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.androidGreen)
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.top, 6)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Esc is the name's while one is being typed or edited (see
        // escapePage). One answer is watched, and only its new value used:
        // read from the view inside the closure, the names would be the ones
        // from before the change, and two closures set each other back.
        // With Android off there is no field, so no name to drop.
        .onChange(of: model.activeSerial != nil && (renaming != nil || !newName.isEmpty)) { model.editingName = $0 }
        .onChange(of: model.editsDropped) { _ in
            renaming = nil
            newName = ""
        }
        // The profile being renamed can go while its name is open, and
        // all of them do when Android is turned off.
        .onChange(of: model.identities.map(\.userId)) { ids in
            if let id = renaming, !ids.contains(id) { renaming = nil }
        }
        .onDisappear { model.editingName = false }
    }

    /// Profiles live in Android, so there is nothing to list while it is off.
    @ViewBuilder private var off: some View {
        VStack(spacing: 10) {
            if model.avds.isEmpty {
                Text("Profiles appear here once Android is set up.")
                    .font(.caption).foregroundStyle(Color.slateTextDim)
            } else if model.boot != nil {
                ProgressView().controlSize(.small)
                Text("Starting Android…")
                    .font(.caption).foregroundStyle(Color.slateTextDim)
            } else {
                Text("Android is off.")
                    .font(.caption).foregroundStyle(Color.slateTextDim)
                Button("Turn On") { model.togglePower() }
                    .buttonStyle(.bordered)
                    .tint(.androidGreen)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        model.createIdentity(name: name)
        newName = ""
    }

    private func commit() {
        if let id = renaming { model.renameProfile(id: id, to: draft) }
        renaming = nil
    }

    private func summary(of user: EmulatorManager.AndroidUser) -> String {
        let count = model.activeApps.filter { $0.userId == user.userId }.count
        return count == 0 ? "No apps yet" : count == 1 ? "1 app" : "\(count) apps"
    }

    private func row(_ user: EmulatorManager.AndroidUser) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "person.crop.circle")
                .font(.title2)
                .foregroundStyle(Color.androidGreen)

            if renaming == user.userId {
                TextField("Name", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commit)
                Button("Done", action: commit)
                    .controlSize(.small)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(user.name)
                        .font(.body).bold()
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(summary(of: user))
                        .font(.caption2)
                        .foregroundStyle(Color.slateTextDim)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    commit()
                    draft = user.name
                    renaming = user.userId
                } label: {
                    Image(systemName: "pencil").frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.slateTextDim)
                .help("Rename")
                .accessibilityLabel("Rename \(user.name)")

                if user.userId != 0 {
                    Button {
                        model.deleteIdentity(id: user.userId)
                    } label: {
                        Image(systemName: "trash").frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.slateRed)
                    .help("Erase this profile")
                    .accessibilityLabel("Erase \(user.name)")
                }
            }
        }
        .padding(.horizontal, SettingsMetrics.inset)
        .padding(.vertical, 10)
        .groupedPanel()
    }
}

enum SettingsMetrics {
    /// From a panel's edge to what is written on it.
    static let inset: CGFloat = 14
}

/// Rows grouped the way an iPhone's Settings groups them: a small heading
/// above, the rows on one panel with a hairline between them, a note below.
/// One place to keep every page of settings reading the same way.
struct SettingsGroup<Content: View>: View {
    var title: String? = nil
    /// Said above the rows: what has to be read before choosing among them.
    var lead: String? = nil
    var note: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.caption)
                    .textCase(.uppercase)
                    .foregroundStyle(Color.slateTextDim)
                    .padding(.horizontal, SettingsMetrics.inset)
                    .accessibilityAddTraits(.isHeader)
            }
            if let lead {
                Text(lead)
                    .font(.caption)
                    .foregroundStyle(Color.slateTextDim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, SettingsMetrics.inset)
            }
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .groupedPanel()
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Color.slateTextDim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, SettingsMetrics.inset)
            }
        }
    }
}

/// One row of a group.
struct SettingsRow<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(.horizontal, SettingsMetrics.inset)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// The line between two rows: it starts where the writing does.
struct SettingsHairline: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.1))
            .frame(height: 0.5)
            .padding(.leading, SettingsMetrics.inset)
    }
}

// APP VIEW: Settings — what people change up top, upkeep folded under Advanced.
struct SettingsAppView: View {
    @ObservedObject var model: AppModel
    @State private var showAdvanced = false
    @State private var showStorageDetails = false

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "—"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            SettingsGroup(title: "Notifications") {
                switchRow("Android notifications on this Mac",
                          "For the apps on your home screen, while the phone is on.",
                          $model.macNotifications)
                SettingsHairline()
                switchRow("Start Android when andross opens",
                          "So notifications arrive without opening an app first.",
                          $model.startsAndroidOnOpen)
                SettingsHairline()
                switchRow("Open andross at login",
                          model.loginNeedsApproval
                              ? "Switched off in System Settings → General → Login Items. Allow andross there."
                              : "With the one above, Android is on whenever this Mac is.",
                          Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
            }

            SettingsGroup(title: "Storage") {
                valueRow("Phones", model.hostAvdSize)
                SettingsHairline()
                foldRow("Details", isOpen: $showStorageDetails)
                if showStorageDetails {
                    ForEach(model.appStorageStats, id: \.packageName) { app in
                        SettingsHairline()
                        valueRow(AppCatalog.displayName(for: app.packageName),
                                 humanBytes(app.totalKnownSize), accent: true)
                            .help(app.packageName)
                    }
                    SettingsHairline()
                    valueRow("andross app", model.hostAppSize)
                    SettingsHairline()
                    valueRow("Temporary files", model.hostTempSize)
                }
            }
            .onAppear { model.refreshStorageStats() }

            SettingsGroup {
                foldRow("Advanced", isOpen: $showAdvanced)
            }
            if showAdvanced { advanced }

            SettingsGroup {
                valueRow("Version", appVersion)
            }
        }
    }

    @ViewBuilder private var advanced: some View {
            SettingsGroup(title: "Phones",
                          note: "Android lives in a phone that andross keeps. One is enough for most people; another gives a clean start.") {
                Button {
                    withAnimation(.easeIn(duration: 0.15)) { model.activeApp = .devices }
                } label: {
                    SettingsRow {
                        HStack {
                            Text(model.avds.count == 1 ? "1 phone" : "\(model.avds.count) phones")
                                .foregroundStyle(Color.white.opacity(0.9))
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                                .foregroundStyle(Color.slateTextDim)
                        }
                        .font(.callout)
                    }
                }
                .buttonStyle(.plain)
            }

            SettingsGroup(title: "Window") {
                switchRow("Keep the phone inside this window",
                          "Turn off to give the phone a window of its own.",
                          Binding(get: { model.headlessBoot }, set: { model.setPhoneInside($0) }))
                SettingsHairline()
                switchRow("Remember window position",
                          "Reopen where you last left the window on screen.",
                          $model.rememberWindowPosition)
            }

            SettingsGroup(title: "Android versions",
                          note: model.systemImages.isEmpty
                              ? "Creating a phone downloads the version it needs."
                              : "Each version takes a few GB. Remove any you're not using — creating a phone downloads it again.") {
                if model.systemImages.isEmpty {
                    SettingsRow {
                        Text("None downloaded yet.").font(.callout).foregroundStyle(Color.slateTextDim)
                    }
                } else {
                    ForEach(Array(model.systemImages.enumerated()), id: \.element.id) { index, image in
                        if index > 0 { SettingsHairline() }
                        SettingsRow { imageRow(image) }
                    }
                }
            }
            .onAppear { model.refreshSystemImages() }

            SettingsGroup(title: "Activity") {
                if model.logs.isEmpty {
                    SettingsRow {
                        Text("Nothing here yet — phone and app actions show up as they happen.")
                            .font(.callout).foregroundStyle(Color.slateTextDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    SettingsRow {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(model.logs.enumerated()), id: \.offset) { _, line in
                                    Text(line).font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Color.white.opacity(0.85))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .frame(height: 160)
                        // The log keeps its bar: the page hides them, but here
                        // it is the only sign that there is more to read.
                        .scrollIndicators(.automatic)
                    }
                    SettingsHairline()
                    Button { model.clearLogs() } label: {
                        SettingsRow { Text("Clear").font(.callout).foregroundStyle(Color.androidGreen) }
                    }
                    .buttonStyle(.plain)
                }
            }

            SettingsGroup(title: "Uninstall andross",
                          lead: "Choose what to remove from this Mac. Phones go to the Trash; the rest can be downloaded again.") {
                // Boxes, not switches: nothing here happens until the button
                // below is pressed, and a switch says "now".
                Group {
                    SettingsRow {
                        Toggle("Move all phones to the Trash, with their apps and logins", isOn: $model.uninstallDeleteAVDs)
                    }
                    SettingsHairline()
                    SettingsRow {
                        if EmulatorManager.shared.androidIsOwn {
                            Toggle("Remove Android. Phones you keep download it again when started.", isOn: $model.uninstallSdk)
                        } else {
                            // A folder other Android tools keep theirs in too:
                            // there is no telling what in it is whose.
                            Text("Android stays: it is in a folder other tools use too (\(EmulatorManager.shared.androidHome)).")
                                .font(.footnote).foregroundStyle(Color.slateTextDim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    SettingsHairline()
                    SettingsRow {
                        Toggle("Delete temporary files", isOn: $model.uninstallTemp)
                    }
                }
                .font(.callout)
                .foregroundStyle(Color.white.opacity(0.9))
                .toggleStyle(.checkbox)

                SettingsHairline()
                Button(role: .destructive) {
                    let alert = NSAlert()
                    alert.messageText = "Uninstall andross?"
                    let phones = model.avds.map(model.displayName).joined(separator: ", ")
                    alert.informativeText = model.uninstallDeleteAVDs && !phones.isEmpty
                        ? "These phones go to the Trash, with their apps and logins: \(phones). Everything else you selected is removed."
                        : "What you selected is removed from this Mac."
                    alert.alertStyle = .critical
                    alert.addButton(withTitle: "Uninstall")
                    alert.addButton(withTitle: "Cancel")
                    if alert.runModal() == .alertFirstButtonReturn {
                        model.runCleanUninstall()
                    }
                } label: {
                    SettingsRow {
                        Text("Uninstall and Clean Up…")
                            .font(.callout)
                            .foregroundStyle(Color.slateRed)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .buttonStyle(.plain)
            }
    }

    /// A row that opens what is under it, where it stands.
    private func foldRow(_ title: String, isOpen: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) { isOpen.wrappedValue.toggle() }
        } label: {
            SettingsRow {
                HStack {
                    Text(title).foregroundStyle(Color.white.opacity(0.9))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(Color.slateTextDim)
                        .rotationEffect(.degrees(isOpen.wrappedValue ? 90 : 0))
                }
                .font(.callout)
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen.wrappedValue ? "Expanded" : "Collapsed")
    }

    /// A name on the left and what it comes to on the right.
    private func valueRow(_ name: String, _ value: String, accent: Bool = false) -> some View {
        SettingsRow {
            HStack {
                Text(name).foregroundStyle(accent ? Color.androidGreen : Color.white.opacity(0.9))
                Spacer()
                Text(value.isEmpty ? "…" : value).foregroundStyle(Color.slateTextDim)
            }
            .font(.callout)
        }
    }

    @ViewBuilder
    private func imageRow(_ image: InstalledImage) -> some View {
        let inUse = model.isImageInUse(image)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(AppCatalog.androidVersionName(apiLevel: image.apiLevel))
                    .foregroundStyle(Color.white.opacity(0.9))
                Text(humanBytes(image.sizeBytes)
                     + (image.sysdirPrefix.contains("playstore") ? " · with Google Play" : " · without Google"))
                    .font(.caption).foregroundStyle(Color.slateTextDim)
            }
            Spacer()
            if inUse {
                // An image a phone is built on can't be reclaimed — say so
                // instead of offering a button that would refuse.
                Text("In use")
                    .font(.caption2).bold()
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.androidGreen.opacity(0.2))
                    .foregroundStyle(Color.androidGreen)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Button(role: .destructive) {
                    model.removeSystemImage(image)
                } label: {
                    Label("Remove", systemImage: "trash").font(.caption)
                }
                .buttonStyle(.borderless)
                .tint(.slateRed)
            }
        }
        .font(.callout)
    }

    /// A setting that is on or off, and takes effect as it is switched: its
    /// name and a line about it on the left, the switch on the right.
    private func switchRow(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        SettingsRow {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout).foregroundStyle(.white)
                    Text(detail).font(.caption).foregroundStyle(Color.slateTextDim)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Toggle(title, isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }
}
