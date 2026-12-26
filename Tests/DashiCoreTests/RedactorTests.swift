import XCTest

@testable import DashiCore

final class RedactorTests: XCTestCase {
    /// Masks each secret shape and leaves ordinary text untouched.
    func testRedactsSecretShapes() {
        let secrets = [
            "sk-abcdef0123456789ABCDEF",  // gitleaks:allow
            "sk-ant-api03-abcDEF0123456789xyz",  // gitleaks:allow
            "Bearer abc.def-123_XYZ",
            String(repeating: "a1b2c3d4", count: 8),
            String(repeating: "5HueCGU8rMjxEXxiPuD5BDku", count: 2),
        ]
        for secret in secrets {
            XCTAssertEqual(Redactor().redact("key \(secret) end"), "key *** end", secret)
        }
        let text = "Usage for today: 1234 input, 567 output tokens."
        XCTAssertEqual(Redactor().redact(text), text)
    }
}
