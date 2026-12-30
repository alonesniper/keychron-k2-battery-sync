// k3batt — Check whether another keyboard uses the K3 battery report format.
// Usage: k3batt [product] [interval-in-seconds]
//   The product name defaults to "Keychron K3".
import Foundation
import IOKit.hid

let args = Array(CommandLine.arguments.dropFirst())
let product = args.count >= 1 ? args[0] : "Keychron K3"
let interval = args.count >= 2 ? (Double(args[1]) ?? 30) : 30

let WANT_TRANSPORT = "Bluetooth"
let REPORT_ID: CFIndex = 3

func stamp() -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f.string(from: Date())
}

func findDevice() -> IOHIDDevice? {
    let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(m, nil)
    IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    guard let all = IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice> else { return nil }
    return all.first {
        (IOHIDDeviceGetProperty($0, kIOHIDProductKey as CFString) as? String) == product &&
        (IOHIDDeviceGetProperty($0, kIOHIDTransportKey as CFString) as? String) == WANT_TRANSPORT
    }
}

func readPercent(_ dev: IOHIDDevice) -> Int? {
    var buf = [UInt8](repeating: 0, count: 64)
    var len = CFIndex(64)
    let r = IOHIDDeviceGetReport(dev, kIOHIDReportTypeInput, REPORT_ID, &buf, &len)
    guard r == kIOReturnSuccess, len >= 2 else { return nil }
    return Int(buf[1])
}

print("k3batt — Polling every \(Int(interval)) seconds for \(product) (Control-C to quit)")
print("Time       Level  Raw report")
print("─────────────────────────────")

var last: Int? = nil
while true {
    if let dev = findDevice() {
        if IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess {
            if let pct = readPercent(dev) {
                var buf = [UInt8](repeating: 0, count: 64)
                var len = CFIndex(64)
                _ = IOHIDDeviceGetReport(dev, kIOHIDReportTypeInput, REPORT_ID, &buf, &len)
                let raw = buf.prefix(max(len, 0)).map { String(format: "%02x", $0) }.joined(separator: " ")
                let delta = last.map { pct - $0 } ?? 0
                let arrow = last == nil ? "" : (delta < 0 ? "  ▼\(-delta)" : delta > 0 ? "  ▲\(delta)" : "")
                print("\(stamp())   \(String(format: "%3d", pct))%   \(raw)\(arrow)")
                last = pct
            } else {
                print("\(stamp())    --    Read failed (the keyboard may be in wired mode)")
            }
            IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeNone))
        } else {
            print("\(stamp())    --    Could not open the device")
        }
    } else {
        print("\(stamp())    --    \(product) not found. Check the Bluetooth connection and keyboard mode.")
    }
    fflush(stdout)
    RunLoop.current.run(until: Date().addingTimeInterval(interval))
}
