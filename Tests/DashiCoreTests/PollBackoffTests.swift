import XCTest

@testable import DashiCore

final class PollBackoffTests: XCTestCase {
    /// Feeds each outcome sequence to a fresh backoff without jitter and checks every delay.
    func testDelaySequences() {
        let cases: [String: (base: TimeInterval, [(PollOutcome, TimeInterval)])] = [
            "success and terminal use the base": (600, [(.success, 600), (.terminal, 600)]),
            "Retry-After is floored but not capped": (
                600,
                [
                    (.rateLimited(retryAfter: 120), 120), (.rateLimited(retryAfter: 5), 90),
                    (.rateLimited(retryAfter: 0), 90), (.rateLimited(retryAfter: 3600), 3600),
                ]
            ),
            "429 without Retry-After doubles up to the cap": (
                100,
                [100, 200, 400, 800, 1600, 1800, 1800].map { (.rateLimited(retryAfter: nil), $0) }
            ),
            "failure doubles from the floor up to the cap": (
                60,
                [90, 120, 240, 480, 960, 1800].map { (.transientFailure, $0) }
            ),
            "success resets the count": (
                600,
                [
                    (.transientFailure, 600), (.transientFailure, 1200), (.success, 600),
                    (.transientFailure, 600),
                ]
            ),
            "base is at least 1 s": (0, [(.success, 1)]),
        ]
        for (name, (base, steps)) in cases {
            var backoff = PollBackoff(baseInterval: base)
            for (index, (outcome, expected)) in steps.enumerated() {
                XCTAssertEqual(
                    backoff.nextDelay(after: outcome) { 0 }, expected, "\(name), step \(index)")
            }
        }
    }

    /// Adds up to 10% jitter and never subtracts it.
    func testJitterIsPositiveAndBounded() {
        var backoff = PollBackoff(baseInterval: 1000)
        XCTAssertEqual(backoff.nextDelay(after: .success) { 1 }, 1100)
        XCTAssertEqual(backoff.nextDelay(after: .success) { 0.5 }, 1050)
        XCTAssertEqual(backoff.nextDelay(after: .rateLimited(retryAfter: 200)) { 0 }, 200)
        XCTAssertEqual(
            backoff.nextDelay(after: .rateLimited(retryAfter: 200)) { 1 }, 220, accuracy: 1e-9)
    }

    /// Parses Retry-After as seconds or an HTTP date, and returns nil when it is absent or invalid.
    func testParseRetryAfter() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let cases: [(String?, TimeInterval?)] = [
            ("90", 90), ("  42  ", 42), ("-5", 0), (nil, nil), ("soon", nil),
            ("Mon, 12 Jan 1970 13:48:40 GMT", 120),
        ]
        for (header, expected) in cases {
            let response = HTTPURLResponse(
                url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, statusCode: 429,
                httpVersion: nil, headerFields: header.map { ["Retry-After": $0] } ?? [:])!
            XCTAssertEqual(
                parseRetryAfter(response, now: now), expected, "\(String(describing: header))")
        }
    }
}
