import Foundation

/// Reads the Claude subscription's rolling limits from the endpoint behind Claude Code's `/usage`.
public struct ClaudeSubscriptionProvider: LimitProvider {
    static let defaultURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    private static let headers = [
        "anthropic-beta": "oauth-2025-04-20", "Content-Type": "application/json",
    ]

    private let cache: ClaudeTokenCache
    private let endpoint: UsageEndpoint
    private let now: @Sendable () -> Date

    public init() {
        self.init(credentials: { try ClaudeCredentials.read() })
    }

    init(
        credentials: @escaping TokenReader<ClaudeOAuthToken>,
        transport: @escaping HTTPTransport = UsageEndpoint.urlSession,
        endpoint: URL = defaultURL,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.cache = ClaudeTokenCache(read: credentials, now: now)
        self.endpoint = UsageEndpoint(
            url: endpoint, allowedHost: "api.anthropic.com", transport: transport)
        self.now = now
    }

    /// Fetches the limits, reading the credentials once more when a cached token is rejected.
    public func currentLimits() async throws -> SubscriptionLimits {
        try endpoint.validate()
        let sent = try readToken()
        do {
            return try await limits(using: sent.token)
        } catch LimitError.needsReauth where sent.isCached {
            let reread = try readToken()
            guard reread.token != sent.token else { throw LimitError.needsReauth }
            return try await limits(using: reread.token)
        }
    }

    /// Reads the token through the cache, mapping reader failures to ``LimitError``.
    private func readToken() throws -> (token: ClaudeOAuthToken, isCached: Bool) {
        do {
            guard let token = try cache.token() else { throw LimitError.notSignedIn }
            return token
        } catch let error as LimitError {
            throw error
        } catch let error as CredentialsError where error.isAccessDenied {
            throw LimitError.keychainDenied
        } catch {
            throw LimitError.requestFailed("credentials: \(error)")
        }
    }

    /// Requests the limits with `token`, dropping it from the cache when it is rejected.
    private func limits(using token: ClaudeOAuthToken) async throws -> SubscriptionLimits {
        do {
            let data = try await endpoint.fetch(
                token: token.accessToken, headers: Self.headers, now: now())
            return try Self.decodeUsage(data, fetchedAt: now())
        } catch LimitError.needsReauth {
            cache.invalidate()
            throw LimitError.needsReauth
        }
    }

    /// Decodes the `limits` array, or the legacy named windows when the array reports none.
    static func decodeUsage(_ data: Data, fetchedAt: Date) throws -> SubscriptionLimits {
        let decoded = try decodeUsagePayload(UsageResponse.self, from: data)
        let windows = (decoded.limits?.value ?? []).compactMap { $0.value?.window }
        if !windows.isEmpty {
            return SubscriptionLimits(windows: windows, fetchedAt: fetchedAt)
        }
        return SubscriptionLimits(
            fiveHour: decoded.fiveHour?.limit, sevenDay: decoded.sevenDay?.limit,
            fetchedAt: fetchedAt)
    }
}

/// The usage payload: the `limits` array, and the legacy named windows that predate it.
private struct UsageResponse: Decodable {
    let fiveHour: Window?
    let sevenDay: Window?
    let limits: Lenient<[Lenient<Entry>]>?

    struct Window: Decodable {
        let utilization: Double?
        let resetsAt: String?

        var limit: RollingLimit { rollingLimit(utilization, resetsAt) }
    }

    struct Entry: Decodable {
        let kind: String?
        let percent: Double?
        let resetsAt: String?
        let scope: Scope?

        struct Scope: Decodable {
            let model: Model?
            struct Model: Decodable { let displayName: String? }
        }

        /// The titled window, or `nil` for an unknown kind or a scope that names no model.
        var window: LimitWindow? {
            let limit = rollingLimit(percent, resetsAt)
            switch kind {
            case "session": return LimitWindow(title: "5-hour", kind: .session, limit: limit)
            case "weekly_all": return LimitWindow(title: "Weekly", kind: .weekly, limit: limit)
            case "weekly_scoped":
                return scope?.model?.displayName.map {
                    LimitWindow(title: $0, kind: .weeklyScoped, limit: limit)
                }
            default: return nil
            }
        }
    }
}

/// Decodes `T`, or yields a `nil` ``value`` when the payload does not match it.
private struct Lenient<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: any Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// Builds a limit from a percentage and an ISO-8601 reset time.
private func rollingLimit(_ percent: Double?, _ resetsAt: String?) -> RollingLimit {
    RollingLimit(
        utilization: percent ?? 0, resetsAt: resetsAt.flatMap(TimestampParser().date(from:)))
}
