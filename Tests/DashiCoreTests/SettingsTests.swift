import XCTest

@testable import DashiCore

final class SettingsTests: XCTestCase {
    /// Reads a positive DASHI_POLL_INTERVAL and falls back to 300 otherwise.
    func testPollInterval() {
        let cases: [(String?, TimeInterval)] = [
            (nil, 300), ("60", 60), ("abc", 300), ("0", 300), ("-5", 300),
        ]
        for (raw, expected) in cases {
            let env = raw.map { ["DASHI_POLL_INTERVAL": $0] } ?? [:]
            XCTAssertEqual(Settings.pollInterval(env), expected, "\(String(describing: raw))")
        }
    }
}
