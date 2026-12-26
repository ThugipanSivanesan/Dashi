import Foundation

extension TokenLog {
    /// Reads the Codex CLI's session rollouts under `$CODEX_HOME/sessions`.
    static func codex(
        directory: URL = CodexCredentials.homeDirectory().appendingPathComponent("sessions")
    ) -> TokenLog {
        TokenLog(directory: directory, marker: #""token_count""#) { line, decoder in
            (try? decoder.decode(CodexLine.self, from: line))?.turn
        }
    }
}

/// One line of a Codex session rollout.
private struct CodexLine: Decodable {
    let timestamp: String?
    let payload: Payload?

    struct Payload: Decodable {
        let type: String?
        let info: Info?
        struct Info: Decodable { let lastTokenUsage: Usage? }
        struct Usage: Decodable {
            let inputTokens: Int?
            let cachedInputTokens: Int?
            let outputTokens: Int?
        }
    }

    /// The turn this line reports, with cached input split out of the input and nothing priced.
    var turn: LoggedTurn? {
        guard payload?.type == "token_count", let usage = payload?.info?.lastTokenUsage else {
            return nil
        }
        let input = usage.inputTokens ?? 0
        let output = usage.outputTokens ?? 0
        let cached = usage.cachedInputTokens ?? 0
        let fresh = max(0, input - cached)
        return LoggedTurn(
            timestamp: timestamp,
            key: "\(timestamp ?? "")|\(input)|\(output)",
            tokens: ProviderDailyTokens(
                inputTokens: fresh, outputTokens: output, cacheReadTokens: cached,
                unpricedTokens: fresh + output + cached))
    }
}
