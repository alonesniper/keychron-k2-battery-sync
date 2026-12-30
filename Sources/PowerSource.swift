import Foundation
import IOKit

/// Register the keyboard as an accessory power source for macOS.
/// Resolve the three private IOKit symbols with dlsym. The public headers omit them.
final class PowerSource {

    // MARK: - Private API signatures
    // IOPSCreatePowerSource takes one output pointer. The "Type" key specifies the source type.
    private typealias CreateFn     = @convention(c) (UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32
    private typealias SetDetailsFn = @convention(c) (UnsafeMutableRawPointer, CFDictionary) -> Int32
    private typealias ReleaseFn    = @convention(c) (UnsafeMutableRawPointer) -> Int32

    private static let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)

    private static func load<T>(_ name: String, as type: T.Type) -> T? {
        guard let iokit, let symbol = dlsym(iokit, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    private let create     = PowerSource.load("IOPSCreatePowerSource",     as: CreateFn.self)
    private let setDetails = PowerSource.load("IOPSSetPowerSourceDetails", as: SetDetailsFn.self)
    private let release    = PowerSource.load("IOPSReleasePowerSource",    as: ReleaseFn.self)

    /// Keep the handle opaque. Declaring it as CFTypeRef would cause ARC to retain it and crash.
    private var handle: UnsafeMutableRawPointer?

    private(set) var lastError: String?

    var isRegistered: Bool { handle != nil }

    deinit { unregister() }

    /// Register or update the battery entry. Use a stable identifier across launches
    /// so macOS recognizes the same accessory each time.
    @discardableResult
    func publish(name: String,
                 identifier: String,
                 percent: Int,
                 charging: Bool) -> Bool {
        guard let create, let setDetails else {
            lastError = "Could not find the IOPS symbols in IOKit"
            return false
        }

        if handle == nil {
            var created: UnsafeMutableRawPointer?
            let result = create(&created)
            guard result == kIOReturnSuccess, let created else {
                lastError = String(format: "IOPSCreatePowerSource failed (0x%08x)", result)
                return false
            }
            handle = created
        }
        guard let handle else { return false }

        let details: [String: Any] = [
            "Type":                "Accessory Source",
            "Accessory Category":  "Keyboard",
            "Accessory Identifier": identifier,
            "Name":                name,
            "Transport Type":      "Bluetooth",
            "Power Source State":  charging ? "AC Power" : "Battery Power",
            "Current Capacity":    max(0, min(percent, 100)),
            "Max Capacity":        100,
            "Low Warn Level":      20,
            // IOPSKeys.h requires CFBoolean values. Numeric flags can silently hide the charging state.
            "Is Present":          true,
            "Is Charging":         charging,
        ]

        let result = setDetails(handle, details as CFDictionary)
        guard result == kIOReturnSuccess else {
            lastError = String(format: "IOPSSetPowerSourceDetails failed (0x%08x)", result)
            return false
        }

        lastError = nil
        return true
    }

    /// Release the entry explicitly. macOS also removes it when the process exits.
    func unregister() {
        guard let handle else { return }
        _ = release?(handle)
        self.handle = nil
    }
}
