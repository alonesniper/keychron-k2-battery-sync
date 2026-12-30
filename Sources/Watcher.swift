import Foundation
import IOKit.hid

/// Respond to HID connections and removals immediately between polls.
final class Watcher {

    var onConnect: (() -> Void)?
    var onDisconnect: (() -> Void)?

    /// Keep the manager alive to continue receiving callbacks.
    private var manager: IOHIDManager?

    /// Pending device check after a removal.
    private var pendingRecheck: DispatchWorkItem?

    @discardableResult
    func start() -> IOReturn {
        guard manager == nil else { return kIOReturnSuccess }

        let manager = KeyboardModel.makeManager()

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, Watcher.matched, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, Watcher.removed, context)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(),
                                        CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))

        self.manager = manager
        return result
    }

    func stop() {
        guard let manager else { return }
        pendingRecheck?.cancel()
        pendingRecheck = nil
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(),
                                          CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
    }

    deinit { stop() }

    // MARK: - Callbacks

    private static let matched: IOHIDDeviceCallback = { context, _, _, device in
        guard KeyboardModel.model(of: device) != nil else { return }
        from(context)?.onConnect?()
    }

    /// The manager filters by model and transport. If the properties are already gone,
    /// wait briefly before checking for another supported keyboard to publish.
    private static let removed: IOHIDDeviceCallback = { context, _, _, device in
        guard let watcher = from(context) else { return }

        if KeyboardModel.model(of: device) != nil {
            watcher.onDisconnect?()
            return
        }
        watcher.scheduleRecheck()
    }

    // MARK: - Recheck after device properties disappear

    /// Combine a burst of removal callbacks into a single check.
    private static let settleDelay: TimeInterval = 0.1

    private func scheduleRecheck() {
        pendingRecheck?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onDisconnect?() }
        pendingRecheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Watcher.settleDelay, execute: work)
    }

    private static func from(_ context: UnsafeMutableRawPointer?) -> Watcher? {
        guard let context else { return nil }
        return Unmanaged<Watcher>.fromOpaque(context).takeUnretainedValue()
    }
}
