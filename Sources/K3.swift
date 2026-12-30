import Foundation
import IOKit.hid

/// Publish one keyboard at a time, preferring the K3 if both are connected.
enum KeyboardModel: String, CaseIterable {
    case k3 = "Keychron K3"
    case k2 = "Keychron K2"

    /// Limit reads and connection events to these Bluetooth models. Other keyboards can share their VID/PID.
    static func makeManager() -> IOHIDManager {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches = allCases.map { [kIOHIDProductKey: $0.rawValue, kIOHIDTransportKey: "Bluetooth"] }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        return manager
    }

    static func model(of device: IOHIDDevice) -> KeyboardModel? {
        guard IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String == "Bluetooth",
              let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
        else { return nil }
        return KeyboardModel(rawValue: name)
    }
}

/// A single battery reading.
struct K3Reading {
    let model: KeyboardModel
    let percent: Int
    /// The Bluetooth address serves as a stable accessory identifier.
    let identifier: String
    let date: Date
}

/// Read the Keychron K3 or K2 battery level from HID input report 3.
///
/// In the eight-byte report, byte 1 holds the percentage and bytes 2 through 7 hold the Bluetooth address.
/// The descriptor declares a one-byte payload. The six extra bytes contain the BD_ADDR.
enum K3Reader {
    static let reportID: CFIndex = 3

    enum ReadError: Error, CustomStringConvertible {
        case notFound
        case cannotOpen(IOReturn)
        case getReportFailed(IOReturn)
        case shortResponse(Int)
        case invalidResponse

        var description: String {
            switch self {
            case .notFound:
                return "Keyboard not found. Check the Bluetooth connection and keyboard mode."
            case .cannotOpen(let r):
                return String(format: "Could not open the device (0x%08x)", r)
            case .getReportFailed(let r):
                return String(format: "Could not read the HID report (0x%08x)", r)
            case .shortResponse(let n):
                return "HID report too short (\(n) bytes)"
            case .invalidResponse:
                return "Invalid K2 battery report"
            }
        }
    }

    // MARK: - Input Monitoring permission

    static var hasInputMonitoring: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    /// Request access once. macOS prompts only on the first request.
    @discardableResult
    static func requestInputMonitoring() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    /// Create a new manager for a fresh view of connected devices.
    private static func findDevice() -> (IOHIDDevice, KeyboardModel)? {
        let manager = KeyboardModel.makeManager()
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))

        var devices = copyDevices(manager)
        if devices.isEmpty {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            devices = copyDevices(manager)
        }

        for model in KeyboardModel.allCases {
            if let device = devices.first(where: { KeyboardModel.model(of: $0) == model }) {
                return (device, model)
            }
        }
        return nil
    }

    /// Treat a missing device list as an empty set.
    private static func copyDevices(_ manager: IOHIDManager) -> Set<IOHIDDevice> {
        (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
    }

    /// Request a reading explicitly. The keyboard does not send report 3 on its own.
    static func read() throws -> K3Reading {
        guard let (device, model) = findDevice() else { throw ReadError.notFound }

        let openResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openResult == kIOReturnSuccess else { throw ReadError.cannotOpen(openResult) }
        defer { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }

        var buffer = [UInt8](repeating: 0, count: 64)
        var length = CFIndex(buffer.count)
        let result = IOHIDDeviceGetReport(device, kIOHIDReportTypeInput, reportID, &buffer, &length)
        guard result == kIOReturnSuccess else { throw ReadError.getReportFailed(result) }
        guard length >= 2 else { throw ReadError.shortResponse(length) }

        let identifier: String
        if length < 8 {
            guard model == .k3 else { throw ReadError.shortResponse(length) }
            identifier = "keychron-k3"
        } else {
            let address = buffer[2..<8]
            if model == .k2 {
                guard buffer[0] == reportID, buffer[1] <= 100,
                      !address.allSatisfy({ $0 == 0 }), !address.allSatisfy({ $0 == 0xff })
                else { throw ReadError.invalidResponse }
            }
            let format = model == .k2 ? "%02X" : "%02x"
            identifier = address.map { String(format: format, $0) }.joined(separator: ":")
        }

        return K3Reading(model: model, percent: min(Int(buffer[1]), 100),
                         identifier: identifier,
                         date: Date())
    }
}
