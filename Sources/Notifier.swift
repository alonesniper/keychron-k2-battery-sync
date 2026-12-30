import Foundation

/// 系统横幅：低电量提醒（每档报一次、回升到 22% 重置）
///
/// 走 osascript，不用 UNUserNotificationCenter（后者要求打包成 .app）。
final class Notifier {

    private let thresholds = [20, 10]
    private static let notifiedKey = "lowBatteryNotifiedThresholds"

    var emit: ((String) -> Void)?

    func check(model: KeyboardModel, percent: Int, charging: Bool) {
        // 保留 K3 原有提醒记录，切换型号时互不影响。
        let key = model == .k3 ? Self.notifiedKey : Self.notifiedKey + ".k2"
        var alreadyNotified = Set(UserDefaults.standard.array(forKey: key) as? [Int] ?? [])
        // 回升到 22% 才开始新一轮提醒，避免阈值附近波动反复弹窗。
        if percent >= 22 {
            if !alreadyNotified.isEmpty { UserDefaults.standard.removeObject(forKey: key) }
            return
        }
        guard !charging else { return }

        let reached = thresholds.filter { percent <= $0 }
        guard reached.contains(where: { !alreadyNotified.contains($0) }) else { return }
        // 一次跨过两档时一起记下，只发一条横幅；记录落盘供重启后恢复。
        alreadyNotified.formUnion(reached)
        UserDefaults.standard.set(Array(alreadyNotified), forKey: key)
        showBanner(title: model.rawValue,
                   body: "电量剩余 \(percent)%")
    }

    /// 单发一条横幅，不走阈值状态机。给「起不来」这类一次性原因用。
    /// blocking 时在调用线程跑完再返回——紧接着 exit() 的场合必须用它。
    func announce(title: String, subtitle: String = "", body: String, blocking: Bool = false) {
        showBanner(title: title, body: body, subtitle: subtitle, blocking: blocking)
    }

    private func showBanner(title: String, body: String, subtitle: String = "", blocking: Bool = false) {
        let script = """
            on run argv
                display notification (item 1 of argv) with title (item 2 of argv) subtitle (item 3 of argv) sound name "Basso"
            end run
            """
        // argv 顺序：body、title、subtitle。
        let argv = ["-e", script, body, title, subtitle]

        let run = { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = argv

            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus != 0 else { return }
                self?.report("横幅发不出去：osascript 退出码 \(process.terminationStatus)")
            } catch {
                self?.report("横幅发不出去：\(error.localizedDescription)")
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
