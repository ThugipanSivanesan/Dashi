import Foundation

/// Reads the Codex (ChatGPT) subscription's rolling limits from the endpoint the Codex CLI uses.
public struct CodexSubscriptionProvider: LimitProvider {
    static let defaultURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!

    private let credentials: TokenReader<CodexOAuthToken>
    private let endpoint: UsageEndpoint
    private let now: @Sendable () -> Date

    public init() {
        self.init(credentials: { try CodexCredentials.read() })
    }

    init(
        credentials: @escaping TokenReader<CodexOAuthToken>,
        transport: @escaping HTTPTransport = UsageEndpoint.urlSession,
        endpoint: URL = defaultURL,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.credentials = credentials
        self.endpoint = UsageEndpoint(
            url: endpoint, allowedHost: "chatgpt.com", transport: transport)
        self.now = now
    }

    public func currentLimits() async throws -> SubscriptionLimits {
        try endpoint.validate()
        let stored: CodexOAuthToken?
        do {
            stored = try credentials()
        } catch {
            throw LimitError.requestFailed("credentials: \(error)")
        }
        guard let token = stored else { throw LimitError.notSignedIn }

        var headers = ["Accept": "application/json", "User-Agent": "Dashi"]
        headers["ChatGPT-Account-Id"] = token.accountId
        let data = try await endpoint.fetch(
            token: token.accessToken, headers: headers, now: now())
        return try Self.decodeUsage(data, fetchedAt: now())
    }

    /// Decodes the payload, placing each window by its length and not by its position.
    static func decodeUsage(_ data: Data, fetchedAt: Date) throws -> SubscriptionLimits {
        struct Response: Decodable {
            let rateLimit: RateLimit?
            struct RateLimit: Decodable {
                let primaryWindow: Window?
                let secondaryWindow: Window?
            }
            struct Window: Decodable {
                let usedPercent: Double?
                let resetAt: Double?
                let limitWindowSeconds: Double?
            }
        }
        let rateLimit = try decodeUsagePayload(Response.self, from: data).rateLimit
        let windows = [rateLimit?.primaryWindow, rateLimit?.secondaryWindow].compactMap { $0 }
        func limit(where matches: (Double) -> Bool) -> RollingLimit? {
            windows.first { $0.limitWindowSeconds.map(matches) ?? false }.map {
                RollingLimit(
                    utilization: $0.usedPercent ?? 0,
                    resetsAt: $0.resetAt.map(Date.init(timeIntervalSince1970:)))
            }
        }
        let oneDay: Double = 24 * 3600
        return SubscriptionLimits(
            fiveHour: limit { $0 < oneDay }, sevenDay: limit { $0 >= oneDay },
            fetchedAt: fetchedAt)
    }
}
