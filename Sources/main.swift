import AppKit

/// Background service that syncs Keychron K3 and K2 battery levels with macOS.
///
/// K3BatterySyncService accepts --hide, --show, and --debug on|off.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var statusItem: NSStatusItem?
    private let menu = NSMenu()

    private let powerSource = PowerSource()
    private let notifier = Notifier()
    private let watcher = Watcher()

    private var lastReading: K3Reading?
    private var lastError: String?
    private var timer: Timer?
    private var pollCount = 0
    /// Retain the signal sources so their handlers remain active.
    private var signalSources: [DispatchSourceSignal] = []

    private let pollInterval: TimeInterval = 120
    private let lowThreshold = 20

    /// A nil value means the first read is still pending.
    private var devicePresent: Bool?
    /// Pause periodic polling while the screen is locked.
    private var screenLocked = false
    /// Track menu bar visibility to detect changes.
    private var menuBarHidden = false
    private var debugLogging = false

    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    // MARK: - App lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        debugLogging = Prefs.debugLogging
        installSignalHandler()
        requireInputMonitoring()

        notifier.emit = { [weak self] message in self?.say(message) }

        menu.delegate = self
        applyMenuBarVisibility()
        Prefs.observeChanges { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.debugLogging = Prefs.debugLogging
                self.applyMenuBarVisibility()
            }
        }

        startWatchingConnection()
        observeSystemEvents()
    }

    private func startWatchingConnection() {
        watcher.onConnect = { [weak self] in
            self?.say("Bluetooth connected. Reading the battery level now.")
            self?.poll()
        }
        watcher.onDisconnect = { [weak self] in
            self?.say("Bluetooth disconnected. Checking for a keyboard now.")
            self?.poll()
        }

        let result = watcher.start()
        if result != kIOReturnSuccess {
            // Device callbacks can still arrive even if opening the manager fails.
            say(String(format: "⚠️ Could not open the HID manager (0x%08x). Device callbacks may still work.", result))
        }
    }

    private func observeSystemEvents() {
        let center = NSWorkspace.shared.notificationCenter

        // Watch for display wake. The computer itself can wake while the screen is still locked.
        let events: [(NSNotification.Name, String)] = [
            (NSWorkspace.screensDidWakeNotification, "Display woke"),
        ]
        for (name, what) in events {
            _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.say("\(what). Refreshing the battery level.")
                self?.poll()
            }
        }

        // Pause polling on lock and request a reading as soon as the screen unlocks.
        let lockEvents: [(String, Bool)] = [
            ("com.apple.screenIsLocked",   true),
            ("com.apple.screenIsUnlocked", false),
        ]
        for (name, locked) in lockEvents {
            _ = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.screenLocked = locked
                self.say(locked ? "Screen locked. Pausing polling." : "Screen unlocked. Refreshing the battery level.")
                self.poll()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        powerSource.unregister()
        say("Exiting. Removed the keyboard battery entry.")
    }

    // MARK: - Console output

    /// Debug logging is off by default.
    private func say(_ message: String) {
        guard debugLogging else { return }
        print("\(timeFormatter.string(from: Date()))  \(message)")
        fflush(stdout)
    }

    private func installSignalHandler() {
        signalSources = [SIGINT, SIGTERM].map { sig in
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in self?.shutdown() }
            source.resume()
            return source
        }
    }

    private func shutdown() {
        powerSource.unregister()
        say("Exiting. Removed the keyboard battery entry.")
        exit(0)
    }

    /// Request access once. Exit with code 0 if denied so launchd does not keep restarting the service.
    private func requireInputMonitoring() {
        guard !K3Reader.hasInputMonitoring else { return }

        let granted = K3Reader.requestInputMonitoring()
        guard granted || K3Reader.hasInputMonitoring else {
            let why = "Input Monitoring permission is required to read the keyboard battery level."
            // Wait for the notification before exiting. Debug logging is normally off.
            notifier.announce(title: "K3 Battery Sync",
                              subtitle: "Input Monitoring required",
                              body: "Enable K3BatterySyncService in System Settings → Privacy & Security → Input Monitoring, then restart the service.",
                              blocking: true)
            lastError = why
            menuBarHidden = Prefs.menuBarHidden
            writeStatus()
            exit(0)
        }
    }

    // MARK: - Polling

    /// Stop the timer when the keyboard disconnects or the screen locks.
    /// Event handlers can still request readings.
    private func syncPollTimer() {
        if devicePresent == false {
            stopPollTimer("Waiting for the keyboard to reconnect.")
        } else if screenLocked {
            stopPollTimer("Waiting for the screen to unlock.")
        } else {
            startPollTimer()
        }
    }

    private func startPollTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            self?.poll()
        }
        say("Polling every \(Int(pollInterval)) seconds.")
    }

    private func stopPollTimer(_ why: String) {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        say("Polling paused. \(why)")
    }

    private func poll() {
        pollCount += 1
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let outcome = Result { try K3Reader.read() }
            DispatchQueue.main.async { self.apply(outcome) }
        }
    }

    private func apply(_ outcome: Result<K3Reading, Error>) {
        switch outcome {
        case .success(let reading):
            lastError = nil
            if lastReading?.identifier != reading.identifier {
                powerSource.unregister()
            }
            lastReading = reading
            devicePresent = true

            // The battery report has no charging flag. Report the keyboard as discharging.
            let charging = false
            let published = powerSource.publish(name: reading.model.rawValue,
                                                identifier: reading.identifier,
                                                percent: reading.percent,
                                                charging: charging)
            if !published {
                lastError = powerSource.lastError
            }

            let mark = published ? "✓" : "✗ \(lastError ?? "Could not publish battery level")"
            say("\(String(format: "%3d", reading.percent))%     \(mark)")

            notifier.check(model: reading.model, percent: reading.percent, charging: charging)

        case .failure(let error):
            lastError = (error as? K3Reader.ReadError)?.description ?? error.localizedDescription
            let present = !isDisconnected(error)
            devicePresent = present
            say(present ? " ──     Read failed: \(lastError ?? "")"
                        : "Keyboard missing from the HID device list. Bluetooth disconnected.")

            // Remove the entry only after confirming a disconnection.
            if !present, powerSource.isRegistered {
                powerSource.unregister()
                say("Removed the keyboard battery entry.")
            }
        }

        render()
        writeStatus()
        syncPollTimer()
    }

    /// Only .notFound means the keyboard disappeared from the HID device list.
    private func isDisconnected(_ error: Error) -> Bool {
        guard let readError = error as? K3Reader.ReadError else { return false }
        if case .notFound = readError { return true }
        return false
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if !K3Reader.hasInputMonitoring {
            let item = NSMenuItem(title: "⚠️ Enable Input Monitoring…",
                                  action: #selector(openInputMonitoringSettings),
                                  keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            menu.addItem(.separator())
        }

        menu.addItem(label("Connection", connectionText))

        if let reading = lastReading {
            let age = Int(Date().timeIntervalSince(reading.date))
            menu.addItem(label("Battery", "\(reading.percent)%"))
            menu.addItem(label("Updated", age < 90 ? "Just now" : "\(age / 60) min ago"))
            menu.addItem(label("Device", reading.model.rawValue))
        } else {
            menu.addItem(label("Battery", "—"))
            menu.addItem(label("Status", lastError ?? "No reading yet"))
        }

        menu.addItem(.separator())

        let refresh = NSMenuItem(title: "Refresh Now", action: #selector(refreshNow), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)

        let hide = NSMenuItem(title: "Hide Menu Bar Icon", action: #selector(hideMenuBarIcon),
                              keyEquivalent: "")
        hide.target = self
        menu.addItem(hide)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private var connectionText: String {
        switch devicePresent {
        case .some(true):  return "Connected"
        case .some(false): return "Disconnected"
        case nil:          return "Unknown (no reading yet)"
        }
    }

    private func label(_ title: String, _ value: String) -> NSMenuItem {
        let item = NSMenuItem(title: "\(title): \(value)", action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    // MARK: - Menu bar title

    private func render() {
        guard let button = statusItem?.button else { return }

        let text: String
        let color: NSColor

        // Use the connection state and battery level to choose a color, regardless of reading age.
        if devicePresent == false {
            text = "Keychron disconnected"
            color = .secondaryLabelColor
        } else if let reading = lastReading {
            text = "\(reading.percent)%"
            color = reading.percent <= lowThreshold ? .systemRed : .labelColor
        } else {
            text = "Keychron —"
            color = .secondaryLabelColor
        }

        button.attributedTitle = NSAttributedString(
            string: text,
            attributes: [.foregroundColor: color]
        )
    }

    // MARK: - Actions

    @objc private func refreshNow() {
        poll()
    }

    /// Hiding the icon keeps the service running. Use the show command to restore it.
    private func applyMenuBarVisibility() {
        let hidden = Prefs.menuBarHidden
        if !hidden && statusItem == nil {
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            statusItem?.menu = menu
            render()
        }
        statusItem?.isVisible = !hidden
        if hidden != menuBarHidden {
            menuBarHidden = hidden
            say(hidden ? "Menu bar icon hidden. Sync continues. Run ./K3BatterySync.sh show to restore the icon."
                       : "Menu bar icon restored.")
        }
        writeStatus()
    }

    @objc private func hideMenuBarIcon() {
        Prefs.menuBarHidden = true
        applyMenuBarVisibility()
    }

    @objc private func openInputMonitoringSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        NSWorkspace.shared.open(url)
    }

    // MARK: - Status file
    // Save diagnostic information even when the menu bar is unavailable.

    private func writeStatus() {
        var status: [String: Any] = [
            "updated": ISO8601DateFormatter().string(from: Date()),
            "poll_count": pollCount,
            "registered_with_control_center": powerSource.isRegistered,
            "input_monitoring": K3Reader.hasInputMonitoring ? "granted" : "denied_or_unknown",
            "menu_bar_hidden": menuBarHidden,
            "screen_locked": screenLocked,
        ]
        if let devicePresent {
            status["keyboard_in_hid_device_list"] = devicePresent
            status["k3_in_hid_device_list"] = devicePresent && lastReading?.model == .k3
        }
        if let reading = lastReading {
            status["percent"] = reading.percent
            status["product"] = reading.model.rawValue
            status["reading_age_seconds"] = Int(Date().timeIntervalSince(reading.date))
        }
        status["last_error"] = lastError ?? NSNull()

        let directory = Prefs.directory

        guard let data = try? JSONSerialization.data(withJSONObject: status,
                                                     options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: directory.appendingPathComponent("status.json"), options: .atomic)
    }
}

// MARK: - Command-line options
// --hide, --show, and --debug save the preference, notify the service, and exit.

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.contains("--hide") || arguments.contains("--show") {
    let hidden = arguments.contains("--hide")
    Prefs.menuBarHidden = hidden
    Prefs.broadcastChange()
    print("==> Menu bar icon \(hidden ? "hidden" : "restored")")
    exit(0)
}

if let index = arguments.firstIndex(of: "--debug") {
    let value = index + 1 < arguments.count ? arguments[index + 1].lowercased() : ""
    guard value == "on" || value == "off" else {
        print("Usage: K3BatterySyncService --debug {on|off}")
        exit(1)
    }
    Prefs.debugLogging = (value == "on")
    Prefs.broadcastChange()
    print("==> Debug logging \(value == "on" ? "enabled" : "disabled")")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
