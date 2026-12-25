import AppKit
import UserNotifications
import AndrossCore

/// Shows the phone's notifications as the Mac's own.
///
/// They go to this Mac and nowhere else, and only while it is awake: an app that
/// lives here is meant to stay here when you walk away. What piled up meanwhile
/// is told as a count, not replayed one by one.
@MainActor
final class NotificationRelay: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRelay()

    private var feed: NotificationFeed?
    private var serial: String?
    private var pending: [NotificationPost] = []
    private var flush: Task<Void, Never>?
    private var settlingUntil = Date.distantPast
    private var shown: Set<String> = []
    /// Taken back while it was still on its way to the Mac.
    private var withdrawn: Set<String> = []
    /// What each "5 new notifications" stands for, so it leaves with the last of them.
    private var summaries: [String: Set<String>] = [:]
    private var toldRefused = false

    /// Long enough for an app to finish posting one message in two pieces.
    private static let gather: TimeInterval = 0.6
    /// How long the phone gets to catch up after the Mac wakes.
    private static let settleAfterWake: TimeInterval = 20
    /// How long a message waits for a phone that has just come up to say which
    /// apps it has.
    private static let waitForApps: TimeInterval = 20

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(macDidWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    /// Follow this phone, or none.
    func follow(_ serial: String?) {
        guard serial != self.serial else { return }
        feed?.stop()
        feed = nil
        flush?.cancel()
        flush = nil
        pending = []
        shown = []
        withdrawn = []
        summaries = [:]
        self.serial = serial
        guard let serial else { return }
        let feed = NotificationFeed(serial: serial) { event in
            Task { @MainActor in NotificationRelay.shared.receive(event, from: serial) }
        }
        self.feed = feed
        feed.start()
        // Ask now, while someone is looking at andross, so the first message
        // isn't the one that gets lost behind the question.
        Task { _ = await isAllowed() }
    }

    @objc private func macDidWake() {
        settlingUntil = Date().addingTimeInterval(Self.settleAfterWake)
    }

    private func receive(_ event: NotificationEvent, from source: String) {
        guard source == serial else { return }
        switch event {
        case .removed(let key):
            // Read on the phone is read on the Mac.
            pending.removeAll { $0.key == key }
            shown.remove(key)
            if delivering { withdrawn.insert(key) }
            var gone = [key]
            for (summary, keys) in summaries where keys.contains(key) {
                summaries[summary] = keys.count > 1 ? keys.subtracting([key]) : nil
                if keys.count == 1 { gone.append(summary) }
            }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: gone)
        case .posted(let post):
            // Which apps speak up is decided when it is shown: a phone that has
            // just come up hasn't listed its apps yet.
            guard post.isWorthTelling, !(post.alertsOnlyOnce && shown.contains(post.key)) else { return }
            withdrawn.remove(post.key)
            pending.append(post)
            scheduleFlush()
        }
    }

    /// Only the apps on the home grid speak up. Android's own nagging — debug
    /// warnings, sign-in reminders — stays on the phone.
    private func app(for packageName: String, _ userId: Int) -> HomeApp? {
        AppModel.shared.activeApps.first { $0.packageName == packageName && $0.userId == userId }
    }

    private func scheduleFlush() {
        guard flush == nil else { return }
        let wait = max(Self.gather, settlingUntil.timeIntervalSinceNow)
        flush = Task {
            try? await Task.sleep(for: .seconds(wait))
            let patience = Date().addingTimeInterval(Self.waitForApps)
            while !Task.isCancelled, AppModel.shared.activeApps.isEmpty, Date() < patience {
                try? await Task.sleep(for: .seconds(1))
            }
            guard !Task.isCancelled else { return }
            let batch = pending
            pending = []
            delivering = true
            await deliver(batch)
            delivering = false
            withdrawn = []
            flush = nil
            if !pending.isEmpty { scheduleFlush() }
        }
    }

    private var delivering = false

    private func deliver(_ batch: [NotificationPost]) async {
        let phone = AppModel.shared.activeDeviceName
        guard let serial, !batch.isEmpty, await isAllowed() else { return }
        for item in digest(batch.filter { app(for: $0.packageName, $0.userId) != nil }) {
            let content = UNMutableNotificationContent()
            content.sound = .default
            let identifier: String
            let packageName: String, userId: Int
            switch item {
            case .single(let post):
                (identifier, packageName, userId) = (post.key, post.packageName, post.userId)
                guard let app = app(for: packageName, userId) else { continue }
                let said = await Task.detached {
                    EmulatorManager.shared.notificationContent(serial: serial, key: post.key)
                }.value
                // Read on the phone while this was being fetched.
                guard !withdrawn.contains(post.key), serial == self.serial else { continue }
                if let said {
                    content.title = said.title
                    content.subtitle = label(for: app)
                    content.body = said.text
                } else {
                    content.title = label(for: app)
                    content.body = "New notification"
                }
                shown.insert(post.key)
            case .summary(let package, let user, let count):
                (packageName, userId) = (package, user)
                identifier = "summary|\(user)|\(package)"
                guard let app = app(for: packageName, userId) else { continue }
                let keys = Set(batch.filter { $0.packageName == package && $0.userId == user }.map(\.key))
                    .subtracting(withdrawn)
                guard !keys.isEmpty else { continue }
                summaries[identifier] = keys
                shown.formUnion(keys)
                content.title = label(for: app)
                content.body = "\(count) new notifications"
            }
            content.threadIdentifier = "\(userId)|\(packageName)"
            content.userInfo = ["package": packageName, "user": userId, "phone": phone]
            do {
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
            } catch {
                AppModel.shared.log("Couldn't show a notification — \(error.localizedDescription)")
            }
        }
    }

    /// Two copies of one app must never be mistaken for each other.
    private func label(for app: HomeApp) -> String {
        let name = AppCatalog.displayName(for: app.packageName)
        return app.profileName.map { "\(name) · \($0)" } ?? name
    }

    /// macOS asks the person once; afterwards this just reports the answer.
    private func isAllowed() async -> Bool {
        let allowed = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])) ?? false
        if !allowed && !toldRefused {
            toldRefused = true
            AppModel.shared.log("macOS isn't letting andross show notifications — turn them on in System Settings → Notifications.")
        }
        return allowed
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let packageName = info["package"] as? String, let userId = info["user"] as? Int else { return }
        let phone = info["phone"] as? String
        await MainActor.run { self.open(packageName: packageName, userId: userId, phone: phone) }
    }

    /// A notification was clicked.
    func open(packageName: String, userId: Int, phone: String?) {
        let model = AppModel.shared
        // The click says what to open; whatever was open before does not.
        model.showWindow(restoring: false)
        if model.activeSerial != nil {
            // Another phone's copy of the app is not the one that spoke.
            guard phone == nil || phone == model.activeDeviceName,
                  let app = app(for: packageName, userId) else { return }
            model.launchApp(app)
        } else if let phone, phone == model.targetPhone, model.boot == nil,
                  let app = model.cachedApps.first(where: { $0.packageName == packageName && $0.userId == userId }) {
            model.bootAndLaunch(app)
        }
    }
}
