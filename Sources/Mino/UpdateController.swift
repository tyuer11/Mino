import AppKit
import Combine
import Sparkle

/// A hidden Sparkle dialog would keep its session open indefinitely, blocking later checks.
/// Defer background offers without skipping the version. A click always fetches the latest feed.
@MainActor
private final class MinoUpdateDriver: SPUStandardUserDriver {
    var pendingReminder: SUAppcastItem?

    override func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                                  reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if !state.userInitiated && state.stage == .notDownloaded {
            pendingReminder = item
            reply(.dismiss)
        } else {
            super.showUpdateFound(with: item, state: state, reply: reply)
        }
    }
}

/// One Sparkle session shared by Settings, the drawer and the status menu.
@MainActor
final class UpdateController: NSObject, ObservableObject {
    private let defaults: UserDefaults
    private lazy var driver = MinoUpdateDriver(hostBundle: .main, delegate: self)
    private var updater: SPUUpdater?
    private var retry: DispatchWorkItem?
    private let currentBuild: String
    let currentVersion: String
    @Published private(set) var isConfigured = false
    @Published private(set) var canCheck = false
    @Published private(set) var lastCheck: Date?
    @Published private(set) var availableVersion: String? {
        didSet { onAvailabilityChanged?(availableVersion != nil) }
    }
    @Published var automaticallyChecks = false {
        didSet {
            guard let updater, updater.automaticallyChecksForUpdates != automaticallyChecks else { return }
            updater.automaticallyChecksForUpdates = automaticallyChecks
        }
    }

    var onAvailabilityChanged: ((Bool) -> Void)?
    var onReminder: ((String) -> Bool)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
        currentBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        super.init()
    }

    func start() {
        guard updater == nil, !currentBuild.isEmpty,
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        do {
            try updater.start()
        } catch {
            NSLog("Mino 无法启动更新检查：%@", error.localizedDescription)
            return
        }
        self.updater = updater
        automaticallyChecks = updater.automaticallyChecksForUpdates
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastCheck)
        isConfigured = true
        restoreBadge()
    }

    func checkForUpdates() {
        guard let updater, updater.canCheckForUpdates else { return }
        NSApp.activate()
        updater.checkForUpdates()
    }

    // Keep the badge across restarts until the user skips, installs, or the feed changes.
    // Only Sparkle decides eligibility and downloads an update, never this cached label.
    func restoreBadge() {
        guard let saved = defaults.dictionary(forKey: "updates.available") as? [String: String],
              saved["from"] == currentBuild else {
            clearBadge()
            return
        }
        availableVersion = saved["version"]
    }

    func found(version: String, build: String, userInitiated: Bool) {
        retry?.cancel()
        defaults.set(["from": currentBuild, "version": version], forKey: "updates.available")
        availableVersion = version
        guard defaults.string(forKey: "updates.reminded") != build else { return }
        if userInitiated || onReminder?(version) == true {
            defaults.set(build, forKey: "updates.reminded")
        } else {
            // Never replace an Undo action or a save error with a release notice.
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.availableVersion == version, self.onReminder?(version) == true else { return }
                self.defaults.set(build, forKey: "updates.reminded")
            }
            retry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
        }
    }

    func clearBadge() {
        retry?.cancel()
        defaults.removeObject(forKey: "updates.available")
        availableVersion = nil
    }
}

extension UpdateController: SPUUpdaterDelegate {
    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        clearBadge()
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip { clearBadge() }
    }

    // Only offer the action once Sparkle is ready to accept a fresh user-initiated check.
    func updater(_ updater: SPUUpdater, willScheduleUpdateCheckAfterDelay delay: TimeInterval) {
        guard let item = driver.pendingReminder else { return }
        driver.pendingReminder = nil
        if automaticallyChecks {
            found(version: item.displayVersionString, build: item.versionString, userInitiated: false)
        }
    }

    func updaterWillNotScheduleUpdateCheck(_ updater: SPUUpdater) {
        driver.pendingReminder = nil
    }
}

extension UpdateController: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                  state: SPUUserUpdateState) {
        found(version: update.displayVersionString, build: update.versionString, userInitiated: true)
    }
}
