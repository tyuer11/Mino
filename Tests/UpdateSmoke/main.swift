// A throwaway host for Sparkle's real installer, independent of Mino and its data.
import AppKit
import Sparkle

@main
@MainActor
final class Probe: NSObject, NSApplicationDelegate, SPUUserDriver {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let probe = Probe()
        app.delegate = probe
        withExtendedLifetime(probe) { app.run() }
    }

    private let updates = UpdateController()
    private var manualOffer = false
    private lazy var updater = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                                          userDriver: self, delegate: nil)

    private func finish(_ status: String) -> Never {
        let result = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("result")
        try? status.write(to: result, atomically: true, encoding: .utf8)
        exit(status == "presented" || status == "relaunched" ? 0 : 1)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "2" {
            updates.restoreBadge()
            guard updates.availableVersion == nil else { finish("Stale badge after update") }
            finish("relaunched")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { self.finish("Timed out") }
        if CommandLine.arguments.contains("--reminder") {
            // The production controller should notify without presenting a window.
            updates.onReminder = { version in
                guard version == "1.0.1", self.updates.availableVersion == version,
                      !NSApp.windows.contains(where: \.isVisible) else {
                    self.finish("Unexpected background update UI")
                }
                DispatchQueue.main.async { self.checkPresentation() }
                return true
            }
            updates.start()
            guard updates.isConfigured, updates.automaticallyChecks else { finish("Updater disabled") }
            return
        }
        // The second launch accepts the update without automated desktop interaction.
        updates.restoreBadge()
        guard updates.availableVersion == "1.0.1" else { finish("Missing badge after restart") }
        do {
            try updater.start()
            updater.checkForUpdates()
        } catch { finish("\(error as NSError)") }
    }

    private func checkPresentation() {
        guard updates.canCheck else { finish("Update button disabled after reminder") }
        // Only accept the new offer from the manual check. A progress window
        // can already be visible while the second request is still in flight.
        updates.onAvailabilityChanged = { [weak self] available in
            self?.manualOffer = available && self?.updates.availableVersion == "1.0.1"
        }
        updates.checkForUpdates()
        waitForOffer()
    }

    private func waitForOffer() {
        if manualOffer && updates.canCheck && NSApp.windows.contains(where: { window in
            guard window.isVisible, let controller = window.windowController else { return false }
            return Bundle(for: type(of: controller)) == Bundle(for: SPUUpdater.self)
        }) {
            finish("presented")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.waitForOffer() }
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard item.versionString == "2", item.fileURL?.host == "127.0.0.1",
              item.signingValidationStatus == .succeeded else {
            finish("Unexpected test update")
        }
        reply(.install)
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) { reply(.install) }
    func showUpdateNotFoundWithError(_ error: Error) async { finish("\(error as NSError)") }
    func showUpdaterError(_ error: Error) async { finish("\(error as NSError)") }
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        finish("Unexpected permissions prompt")
    }
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) { finish("\(error as NSError)") }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool) async {}
    func dismissUpdateInstallation() {}
}
