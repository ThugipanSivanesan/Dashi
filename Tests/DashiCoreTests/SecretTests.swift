import XCTest

@testable import DashiCore

final class SecretTests: XCTestCase {
    /// Prints only a mask, while reveal() returns the plaintext.
    func testPrintsMaskAndRevealsPlaintext() {
        let secret = Secret("sk-ant-supersecretvalue1234567890")  // gitleaks:allow
        XCTAssertEqual(secret.description, "***")
        XCTAssertEqual(secret.debugDescription, "Secret(***)")
        XCTAssertEqual("\(secret)", "***")
        XCTAssertEqual(String(reflecting: secret), "Secret(***)")
        XCTAssertEqual(secret.reveal(), "sk-ant-supersecretvalue1234567890")  // gitleaks:allow
    }
}
