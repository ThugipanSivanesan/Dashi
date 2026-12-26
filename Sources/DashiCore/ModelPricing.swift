import Foundation

/// One model's API rates in USD per million tokens.
struct ModelRates: Sendable, Equatable {
    let input: Double
    let output: Double

    init(_ input: Double, _ output: Double) {
        self.input = input
        self.output = output
    }

    /// What this usage would have cost, with cache rates as fixed multiples of the input rate.
    func cost(of tokens: PricedTokens) -> Double {
        let perToken =
            Double(tokens.input) * input
            + Double(tokens.output) * output
            + Double(tokens.cacheRead) * (input * 0.1)
            + Double(tokens.cacheWrite5m) * (input * 1.25)
            + Double(tokens.cacheWrite1h) * (input * 2)
        return perToken / 1_000_000
    }
}

/// One turn's token counts, split by price tier.
struct PricedTokens: Sendable, Equatable {
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite5m = 0
    var cacheWrite1h = 0

    var total: Int { input + output + cacheRead + cacheWrite5m + cacheWrite1h }
}

/// Maps a model id to its published rates, leaving an unknown model unpriced.
enum ModelPricing {
    /// Standard list prices; an introductory discount is not applied.
    private static let standard: [String: ModelRates] = [
        "claude-fable-5-1": ModelRates(10, 50),
        "claude-fable-5": ModelRates(10, 50),
        "claude-mythos-5-1": ModelRates(10, 50),
        "claude-mythos-5": ModelRates(10, 50),
        "claude-opus-5": ModelRates(5, 25),
        "claude-opus-4-8": ModelRates(5, 25),
        "claude-opus-4-7": ModelRates(5, 25),
        "claude-opus-4-6": ModelRates(5, 25),
        "claude-sonnet-5": ModelRates(3, 15),
        "claude-sonnet-4-6": ModelRates(3, 15),
        "claude-haiku-4-5": ModelRates(1, 5),
        // Turns that Claude Code generates locally cost nothing.
        "<synthetic>": ModelRates(0, 0),
    ]

    /// Rates for the models that offer fast mode; the others bill at the standard rate.
    private static let fast: [String: ModelRates] = [
        "claude-opus-5": ModelRates(10, 50),
        "claude-opus-4-8": ModelRates(10, 50),
        "claude-opus-4-7": ModelRates(30, 150),
    ]

    /// The rates for `model` at `speed`, or `nil` when either is unknown; no speed means standard.
    static func rates(forModel model: String, speed: String? = nil) -> ModelRates? {
        let id = standard[model] == nil ? undatedModelID(model) : model
        switch speed {
        case nil, "standard": return standard[id]
        case "fast": return fast[id] ?? standard[id]
        default: return nil
        }
    }

    /// Drops a trailing `-YYYYMMDD` snapshot suffix.
    private static func undatedModelID(_ model: String) -> String {
        let suffix = model.suffix(9)
        guard suffix.count == 9, suffix.first == "-", suffix.dropFirst().allSatisfy(\.isNumber)
        else { return model }
        return String(model.dropLast(9))
    }
}

/// Formats a USD amount, e.g. `$4.12`.
public func formatUSD(_ amount: Double) -> String {
    String(format: "$%.2f", amount)
}
