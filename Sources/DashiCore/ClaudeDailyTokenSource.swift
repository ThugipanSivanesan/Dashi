import Foundation

extension TokenLog {
    /// Reads Claude Code's transcripts under `~/.claude/projects`.
    static func claude(
        directory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects")
    ) -> TokenLog {
        TokenLog(directory: directory, marker: #""usage""#) { line, decoder in
            (try? decoder.decode(ClaudeLine.self, from: line))?.turn
        }
    }
}

/// One line of a Claude Code transcript.
private struct ClaudeLine: Decodable {
    let timestamp: String?
    let requestId: String?
    let message: Message?

    struct Message: Decodable {
        let id: String?
        let model: String?
        let usage: Usage?
    }

    struct Usage: Decodable {
        let inputTokens: Int?
        let outputTokens: Int?
        let cacheCreationInputTokens: Int?
        let cacheReadInputTokens: Int?
        let cacheCreation: CacheCreation?
        let speed: String?

        /// The capital `M` and `H` are what `convertFromSnakeCase` produces from `ephemeral_5m_…`.
        struct CacheCreation: Decodable {
            let ephemeral5MInputTokens: Int?
            let ephemeral1HInputTokens: Int?
        }

        /// The usage split by price tier, with an unknown cache tier counted as 5-minute.
        var priced: PricedTokens {
            let write1h = cacheCreation?.ephemeral1HInputTokens ?? 0
            let write5m =
                cacheCreation?.ephemeral5MInputTokens ?? (cacheCreationInputTokens ?? 0) - write1h
            return PricedTokens(
                input: inputTokens ?? 0, output: outputTokens ?? 0,
                cacheRead: cacheReadInputTokens ?? 0,
                cacheWrite5m: max(0, write5m), cacheWrite1h: write1h)
        }
    }

    /// The turn this line reports, or `nil` when it has no usage.
    var turn: LoggedTurn? {
        guard let message, let usage = message.usage else { return nil }
        let priced = usage.priced
        let rates = message.model.flatMap { ModelPricing.rates(forModel: $0, speed: usage.speed) }
        let hasID = requestId != nil || message.id != nil
        return LoggedTurn(
            timestamp: timestamp,
            key: hasID ? "\(requestId ?? "")|\(message.id ?? "")" : nil,
            tokens: ProviderDailyTokens(
                inputTokens: priced.input,
                outputTokens: priced.output,
                cacheCreationTokens: usage.cacheCreationInputTokens ?? 0,
                cacheReadTokens: priced.cacheRead,
                costUSD: rates?.cost(of: priced) ?? 0,
                unpricedTokens: rates == nil ? priced.total : 0))
    }
}
