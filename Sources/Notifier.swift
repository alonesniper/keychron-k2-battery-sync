import Foundation

/// Show one low-battery notification per threshold and reset at 22%.
///
/// Use osascript because UNUserNotificationCenter requires an app bundle.
final class Notifier {

    private let thresholds = [20, 10]
    private static let notifiedKey = "lowBatteryNotifiedThresholds"

    var emit: ((String) -> Void)?

    func check(model: KeyboardModel, percent: Int, charging: Bool) {
        // Keep the existing K3 history and track K2 notifications separately.
        let key = model == .k3 ? Self.notifiedKey : Self.notifiedKey + ".k2"
        var alreadyNotified = Set(UserDefaults.standard.array(forKey: key) as? [Int] ?? [])
        // Wait until 22% to avoid repeated alerts near a threshold.
        if percent >= 22 {
            if !alreadyNotified.isEmpty { UserDefaults.standard.removeObject(forKey: key) }
            return
        }
        guard !charging else { return }

        let reached = thresholds.filter { percent <= $0 }
        guard reached.contains(where: { !alreadyNotified.contains($0) }) else { return }
        // Save all thresholds crossed by this reading, but show only one notification.
        alreadyNotified.formUnion(reached)
        UserDefaults.standard.set(Array(alreadyNotified), forKey: key)
        showBanner(title: model.rawValue,
                   body: "\(percent)% battery remaining")
    }

    /// Show a one-time notice, such as a startup error, without changing the alert thresholds.
    /// Use blocking mode when the caller is about to exit.
    func announce(title: String, subtitle: String = "", body: String, blocking: Bool = false) {
        showBanner(title: title, body: body, subtitle: subtitle, blocking: blocking)
    }

    private func showBanner(title: String, body: String, subtitle: String = "", blocking: Bool = false) {
        let script = """
            on run argv
                display notification (item 1 of argv) with title (item 2 of argv) subtitle (item 3 of argv) sound name "Basso"
            end run
            """
        // Pass the body, title, and subtitle to the script in that order.
        let argv = ["-e", script, body, title, subtitle]

        let run = { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = argv

            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus != 0 else { return }
                self?.report("Could not show notification. osascript exited with code \(process.terminationStatus)")
            } catch {
                self?.report("Could not show notification: \(error.localizedDescription)")
            }
        }

        if blocking {
            run()
        } else {
            DispatchQueue.global(qos: .utility).async(execute: run)
        }
    }

    private func report(_ message: String) {
        DispatchQueue.main.async { [weak self] in self?.emit?(message) }
    }
}
