import Foundation
import IOKit.hid

/// 盯 HID 设备树，键盘连上 / 断开立刻回调，不用等轮询。
final class Watcher {

    var onConnect: (() -> Void)?
    var onDisconnect: (() -> Void)?

    /// 必须持有，否则 manager 释放后回调不再来。
    private var manager: IOHIDManager?

    /// 攒着的那次「拆完再看一眼设备树」。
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

    // MARK: - 回调

    private static let matched: IOHIDDeviceCallback = { context, _, _, device in
        guard KeyboardModel.model(of: device) != nil else { return }
        from(context)?.onConnect?()
    }

    /// manager 已按型号和蓝牙过滤。节点属性已拆掉时稍等再让服务重新枚举，
    /// 即使还有另一把兼容键盘，也需要重新读取并切换电源记录。
    private static let removed: IOHIDDeviceCallback = { context, _, _, device in
        guard let watcher = from(context) else { return }

        if KeyboardModel.model(of: device) != nil {
            watcher.onDisconnect?()
            return
        }
        watcher.scheduleRecheck()
    }

    // MARK: - 认不出的移除：问设备树

    /// 成批拆除的回调连着来，攒一下并成一次查询。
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
