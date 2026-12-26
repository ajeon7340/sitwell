import Foundation

/// A short on-device trail of tracking events, for working out what happened off screen on
/// a real phone. Debug and sandbox (TestFlight, App Review) builds only. Holds times, states and whole-degree
/// angles, nothing that identifies anyone, and leaves the phone only if the tester copies it.
enum TrackingLog {
    static let isEnabled: Bool = {
        #if DEBUG
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }()

    private static let maxLines = 500
    private static let queue = DispatchQueue(label: "sitwell.tracking-log", qos: .utility)
    private static let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("tracking-log.txt")

    static func note(_ event: String) {
        guard isEnabled else { return }
        let date = Date()
        queue.async {
            var lines = read().split(separator: "\n").suffix(maxLines - 1).map(String.init)
            lines.append("\(date.formatted(.iso8601)) \(event)")
            try? lines.joined(separator: "\n").write(
                to: url, atomically: true, encoding: .utf8)
        }
    }

    static func text() -> String { queue.sync { read() } }

    private static func read() -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}
