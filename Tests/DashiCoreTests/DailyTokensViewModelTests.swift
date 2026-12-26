import XCTest

@testable import DashiCore

@MainActor
final class DailyTokensViewModelTests: XCTestCase {
    /// Publishes each reader's total on its own field, keeping an unavailable one nil.
    func testLoadPublishesBothProviders() async {
        let claude = ProviderDailyTokens(inputTokens: 100, outputTokens: 20, unpricedTokens: 120)
        let codex = ProviderDailyTokens(inputTokens: 7, outputTokens: 3, unpricedTokens: 10)
        let cases: [(ProviderDailyTokens?, ProviderDailyTokens?)] = [
            (claude, codex), (nil, codex), (claude, nil),
        ]
        for (claude, codex) in cases {
            let model = DailyTokensViewModel(claude: { claude }, codex: { codex })
            XCTAssertNil(model.tokens)
            await model.load()
            XCTAssertEqual(
                model.tokens, DailyTokens(claude: claude, codex: codex),
                "claude: \(String(describing: claude)), codex: \(String(describing: codex))")
        }
    }
}
