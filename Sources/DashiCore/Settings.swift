import Foundation

/// Configuration read from the environment.
public enum Settings {
    /// Seconds between usage polls: `DASHI_POLL_INTERVAL`, or 300 when it is missing or invalid.
    public static func pollInterval(
        _ env: [String: String] = ProcessInfo.processInfo.environment
    ) -> TimeInterval {
        env["DASHI_POLL_INTERVAL"].flatMap(TimeInterval.init).flatMap { $0 > 0 ? $0 : nil } ?? 300
    }
}
