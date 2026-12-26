import Foundation

/// One provider's token usage today, by category.
public struct ProviderDailyTokens: Sendable, Equatable {
    var inputTokens = 0
    var outputTokens = 0
    var cacheCreationTokens = 0
    var cacheReadTokens = 0
    /// What the priced tokens would have cost at pay-as-you-go API rates.
    public internal(set) var costUSD = 0.0
    /// Tokens from turns with no known rate, which ``costUSD`` omits.
    public internal(set) var unpricedTokens = 0

    public var total: Int {
        inputTokens + outputTokens + cacheCreationTokens + cacheReadTokens
    }

    public var isFullyPriced: Bool { unpricedTokens == 0 }

    static func += (lhs: inout Self, rhs: Self) {
        lhs.inputTokens += rhs.inputTokens
        lhs.outputTokens += rhs.outputTokens
        lhs.cacheCreationTokens += rhs.cacheCreationTokens
        lhs.cacheReadTokens += rhs.cacheReadTokens
        lhs.costUSD += rhs.costUSD
        lhs.unpricedTokens += rhs.unpricedTokens
    }
}

/// Today's usage per provider, where `nil` means the provider has no logs.
public struct DailyTokens: Sendable, Equatable {
    public let claude: ProviderDailyTokens?
    public let codex: ProviderDailyTokens?
}

/// Reads one provider's usage today, returning `nil` when its logs are missing.
typealias DailyTokenReader = @Sendable () -> ProviderDailyTokens?

/// Formats a token count compactly, e.g. `823`, `5.6K`, `340K`, `1.2M`, `3.4B`.
public func formatTokenCount(_ count: Int) -> String {
    let sign = count < 0 ? "-" : ""
    guard count.magnitude >= 1_000 else { return "\(count)" }
    var scaled = Double(count.magnitude)
    var suffix = ""
    // Rounding comes before the unit check, so 999_950 prints as `1M` and not as `1000K`.
    for (divisor, unit) in [(1e3, "K"), (1e6, "M"), (1e9, "B")] {
        scaled = (Double(count.magnitude) / divisor * 10).rounded() / 10
        suffix = unit
        if scaled < 1_000 { break }
    }
    let format = scaled == scaled.rounded() ? "%.0f" : "%.1f"
    return sign + String(format: format, scaled) + suffix
}
