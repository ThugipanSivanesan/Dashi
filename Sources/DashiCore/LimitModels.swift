import Foundation

/// A rolling usage window's state.
public struct RollingLimit: Sendable, Equatable {
    /// Percentage of the allowance used so far, 0...100.
    public let utilization: Double
    public let resetsAt: Date?
}

/// One reported usage window with its display title.
public struct LimitWindow: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case session
        case weekly
        /// One model's weekly allowance.
        case weeklyScoped
    }

    public let title: String
    public let kind: Kind
    public let limit: RollingLimit
}

/// The windows a provider reported at one point in time.
public struct SubscriptionLimits: Sendable, Equatable {
    public let windows: [LimitWindow]
    public let fetchedAt: Date

    public var fiveHour: RollingLimit? { windows.first { $0.kind == .session }?.limit }
    public var sevenDay: RollingLimit? { windows.first { $0.kind == .weekly }?.limit }
}

extension SubscriptionLimits {
    /// Builds the two named windows, omitting each one whose limit is `nil`.
    init(fiveHour: RollingLimit?, sevenDay: RollingLimit?, fetchedAt: Date) {
        self.init(
            windows: [
                fiveHour.map { LimitWindow(title: "5-hour", kind: .session, limit: $0) },
                sevenDay.map { LimitWindow(title: "Weekly", kind: .weekly, limit: $0) },
            ].compactMap { $0 },
            fetchedAt: fetchedAt)
    }
}

/// Why the limits could not be read.
public enum LimitError: Error, Equatable {
    case notSignedIn
    case needsReauth
    /// HTTP 429, with the server's `Retry-After` in seconds when it sent one.
    case rateLimited(retryAfter: TimeInterval?)
    case keychainDenied
    case requestFailed(String)
}

/// A source of one subscription's rolling limits.
public protocol LimitProvider: Sendable {
    func currentLimits() async throws -> SubscriptionLimits
}
