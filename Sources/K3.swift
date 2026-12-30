import Foundation
import IOKit.hid

/// 单个配件电源。两款同时连接时沿用 K3。
enum KeyboardModel: String, CaseIterable {
    case k3 = "Keychron K3"
    case k2 = "Keychron K2"

    /// 读取和监听只枚举这两款蓝牙设备。不同键盘可能共用 VID/PID。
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

/// 一次电量读数。
struct K3Reading {
    let model: KeyboardModel
    let percent: Int
    /// 键盘蓝牙地址，用作稳定的 Accessory Identifier。
    let identifier: String
    let date: Date
}

/// 从 Keychron K3 / K2 读电量（HID report 3）。
///
/// report 3 返回 8 字节：`byte[1]` 是电量，`byte[2..<8]` 是蓝牙地址。
/// descriptor 声明 report 3 只有 1 字节，实际多出的 6 字节正好是 BD_ADDR。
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
                return "没找到键盘（未连接 / 不在蓝牙模式）"
            case .cannotOpen(let r):
                return String(format: "无法打开设备 (0x%08x)", r)
            case .getReportFailed(let r):
                return String(format: "读取 report 失败 (0x%08x)", r)
            case .shortResponse(let n):
                return "返回数据过短 (\(n) 字节)"
            case .invalidResponse:
                return "K2 电量报告无效"
            }
        }
    }

    // MARK: - 输入监控权限

    static var hasInputMonitoring: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    /// 主动请求一次授权（系统只在没问过时弹窗）。
    @discardableResult
    static func requestInputMonitoring() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    /// 每次新建 manager 重新枚举，拿到全新视图。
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

    /// nil 和空集合作一个意思：这次没问到。
    private static func copyDevices(_ manager: IOHIDManager) -> Set<IOHIDDevice> {
        (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
    }

    /// 读一次电量。键盘不会主动推 report 3，只能问。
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
