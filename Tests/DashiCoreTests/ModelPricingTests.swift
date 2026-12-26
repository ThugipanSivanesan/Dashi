import XCTest

@testable import DashiCore

final class ModelPricingTests: TokenLogTestCase {
    func testRatesPerModelAndSpeed() {
        let cases: KeyValuePairs<ModelRates?, [String]> = [
            ModelRates(10, 50): [
                "claude-fable-5-1", "claude-fable-5", "claude-mythos-5-1", "claude-mythos-5",
                "claude-fable-5-1-20260901", "claude-fable-5-1 fast", "claude-opus-4-8 fast",
                "claude-opus-5 fast", "claude-opus-5-20260101 fast",
            ],
            ModelRates(5, 25): [
                "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6",
                "claude-opus-5-20260101", "claude-opus-4-8 standard",
            ],
            ModelRates(30, 150): ["claude-opus-4-7 fast"],
            ModelRates(3, 15): ["claude-sonnet-5", "claude-sonnet-4-6", "claude-sonnet-5 fast"],
            ModelRates(1, 5): ["claude-haiku-4-5", "claude-haiku-4-5-20251001"],
            ModelRates(0, 0): ["<synthetic>"],
            nil: [
                "gpt-5.5", "claude-opus-4-5", "", "short", "claude-opus-4-8-2026010",
                "claude-from-the-future fast", "claude-opus-4-8 turbo", "claude-opus-4-8 ",
            ],
        ]
        for (expected, ids) in cases {
            for id in ids {
                let parts = id.split(separator: " ", omittingEmptySubsequences: false)
                let rates = ModelPricing.rates(
                    forModel: String(parts[0]), speed: parts.dropFirst().first.map(String.init))
                XCTAssertEqual(rates, expected, "'\(id)'")
            }
        }
    }

    func testFormatUSD() {
        let cases: [(Double, String)] = [
            (0, "$0.00"), (4.128, "$4.13"), (137.4, "$137.40"), (4.125, "$4.12"), (0.0004, "$0.00"),
        ]
        for (amount, expected) in cases {
            XCTAssertEqual(formatUSD(amount), expected, "\(amount)")
        }
    }

    func testClaudeTurnsArePricedFromTheirLogLines() throws {
        let (opus, input) = ("claude-opus-4-8", #""input_tokens":1000000"#)
        let million = input + #","output_tokens":1000000"#
        let small = #""input_tokens":100,"output_tokens":20"#
        let turn = { self.claudeFile(self.claude(model: $0, usage: $1)) }
        let fast = #","speed":"fast""#
        let real =
            #""input_tokens":2,"cache_creation_input_tokens":8094,"#
            + #""cache_read_input_tokens":13438,"output_tokens":322,"service_tier":"standard","#
            + #""cache_creation":{"ephemeral_1h_input_tokens":8094,"ephemeral_5m_input_tokens":0}"#
        let everyTier =
            million + #","cache_read_input_tokens":1000000,"cache_creation_input_tokens":2000000,"#
            + #""cache_creation":{"ephemeral_1h_input_tokens":1000000,"#
            + #""ephemeral_5m_input_tokens":1000000}"#
        let mixed = claudeFile(
            claude(model: "claude-sonnet-5", usage: input),
            claude(id: "b", model: opus, usage: input),
            claude(id: "c", model: "mystery-model", usage: #""input_tokens":7,"output_tokens":3"#))
        let cases: KeyValuePairs<String, (Scan, (cost: Double, unpriced: Int))> = [
            "real line with split cache tiers": (turn(opus, real), (95_719e-6, 0)),
            "every tier": (turn(opus, everyTier), (5 + 25 + 0.5 + 6.25 + 10, 0)),
            "every tier fast": (turn(opus, everyTier + fast), (10 + 50 + 1 + 12.5 + 20, 0)),
            "missing breakdown bills 5m": (
                turn(opus, #""cache_creation_input_tokens":1000000"#), (6.25, 0)
            ),
            "standard speed": (turn(opus, million + #","speed":"standard""#), (30, 0)),
            "fast speed": (turn(opus, million + fast), (60, 0)),
            "unknown speed": (turn(opus, small + #","speed":"ludicrous""#), (0, 120)),
            "unknown model": (turn("claude-from-the-future", small), (0, 120)),
            "dated model": (turn("claude-haiku-4-5-20251001", million), (6, 0)),
            "synthetic is free": (turn("<synthetic>", million), (0, 0)),
            "mixed models": (mixed, (8, 10)),
        ]
        for (name, (scan, expected)) in cases {
            let tokens = try XCTUnwrap(total(scan), name)
            XCTAssertEqual(tokens.costUSD, expected.cost, accuracy: 1e-9, name)
            XCTAssertEqual(tokens.unpricedTokens, expected.unpriced, name)
            XCTAssertEqual(tokens.isFullyPriced, expected.unpriced == 0, name)
        }
    }

    func testAdditionSumsCostAndUnpricedTokens() {
        var sum = ProviderDailyTokens(inputTokens: 10, costUSD: 1.5, unpricedTokens: 4)
        sum += ProviderDailyTokens(inputTokens: 5, costUSD: 2.25)
        XCTAssertEqual(sum, ProviderDailyTokens(inputTokens: 15, costUSD: 3.75, unpricedTokens: 4))
        XCTAssertTrue(ProviderDailyTokens().isFullyPriced)
    }
}
