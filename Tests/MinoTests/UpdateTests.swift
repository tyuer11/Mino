#if MINO_TEST
import AppKit

@MainActor
func testUpdateReminders() {
    let suite = "MinoUpdates." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let updates = UpdateController(defaults: defaults)
    updates.start()
    precondition(!updates.isConfigured && !updates.canCheck)
    var messages: [String] = []
    var badge = false
    updates.onAvailabilityChanged = { badge = $0 }
    updates.onReminder = { messages.append($0); return true }

    updates.found(version: "1.3.1", build: "22", userInitiated: false)
    updates.found(version: "1.3.1", build: "22", userInitiated: false)
    precondition(badge && messages == ["1.3.1"] && updates.availableVersion == "1.3.1")
    let reopened = UpdateController(defaults: defaults)
    reopened.restoreBadge()
    precondition(reopened.availableVersion == "1.3.1")
    reopened.onReminder = updates.onReminder
    reopened.found(version: "1.3.1", build: "22", userInitiated: false)
    precondition(messages.count == 1)

    updates.found(version: "1.3.2", build: "23", userInitiated: true)
    updates.found(version: "1.3.2", build: "23", userInitiated: false)
    precondition(messages.count == 1 && updates.availableVersion == "1.3.2")
    updates.found(version: "1.4.0", build: "24", userInitiated: false)
    precondition(messages == ["1.3.1", "1.4.0"])
    updates.clearBadge()
    reopened.restoreBadge()
    precondition(!badge && reopened.availableVersion == nil)
    defaults.set(["version": "1.4.0", "from": "23"], forKey: "updates.available")
    updates.restoreBadge()
    precondition(!badge && updates.availableVersion == nil)
}
#endif
