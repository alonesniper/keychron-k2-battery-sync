import Foundation
import CoreFoundation

/// Persist menu bar visibility and debug logging preferences.
enum Prefs {

    /// Tell the running service to reload preferences after a file change.
    private static let changedNotification = "com.lokhsu.k3batterysync.prefsChanged"
    private static let menuBarKey = "menu_bar_hidden"
    private static let debugKey = "debug_logging"

    /// Directory shared by prefs.json and status.json.
    static let directory: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask)[0]
            .appendingPathComponent("K3BatterySync", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static let file = directory.appendingPathComponent("prefs.json")

    private static func load() -> [String: Any] {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return json
    }

    /// Read before writing so a single update preserves the other preferences.
    private static func store(_ key: String, _ value: Bool) {
        var json = load()
        json[key] = value
        guard let data = try? JSONSerialization.data(withJSONObject: json,
                                                     options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? data.write(to: file, options: .atomic)
    }

    static var menuBarHidden: Bool {
        get { load()[menuBarKey] as? Bool ?? true }
        set { store(menuBarKey, newValue) }
    }

    /// Debug logging is off by default.
    static var debugLogging: Bool {
        get { load()[debugKey] as? Bool ?? false }
        set { store(debugKey, newValue) }
    }

    // MARK: - Cross-process notifications
    // A short-lived command such as --show saves the preference. The service updates the UI.

    /// Broadcast a preference change.
    static func broadcastChange() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(changedNotification as CFString),
                                             nil, nil, true)
    }

    /// Subscribe once at service startup.
    static func observeChanges(_ handler: @escaping () -> Void) {
        observer = handler
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        nil,
                                        { _, _, _, _, _ in Prefs.observer?() },
                                        // The observer takes a CFString. Posting requires a CFNotificationName.
                                        changedNotification as CFString,
                                        nil,
                                        .deliverImmediately)
    }

    /// Store the handler here because a C callback cannot capture local variables.
    private static var observer: (() -> Void)?
}
