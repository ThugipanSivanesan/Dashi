import Foundation
import Observation

/// What the gauge shows.
public enum LimitState: Equatable, Sendable {
    case loading
    case loaded(SubscriptionLimits)
    case needsConsent
    case notSignedIn
    case needsReauth
    case keychainDenied
    case failed(String)
}

/// Why a fetch is requested, which selects its throttle policy.
public enum FetchReason: Equatable, Sendable {
    /// The background poll: waits out the full interval.
    case scheduled
    /// The menu opened: skips the interval, but not a rate limit or a recent attempt.
    case popupOpened
    /// The user tapped refresh: waits for a rate limit only up to a cap.
    case manual
}

/// Drives one provider's gauge and spaces its requests.
@MainActor
@Observable
public final class LimitViewModel {
    /// Shortest time between two popup-open fetches.
    static let popupMinInterval: TimeInterval = 60
    /// Longest time a rate limit holds back a manual refresh.
    static let manualRateLimitCap: TimeInterval = 60

    public private(set) var state: LimitState
    /// The end of the current rate limit, or `nil` when there is none.
    public private(set) var rateLimitedUntil: Date?
    public var isRateLimited: Bool { rateLimitedUntil != nil }

    @ObservationIgnored private let provider: any LimitProvider
    @ObservationIgnored private let consent: any ConsentStore
    @ObservationIgnored private let log: RedactingLog?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var backoff: PollBackoff
    @ObservationIgnored private var lastLoaded: SubscriptionLimits?
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var nextAllowedFetch = Date.distantPast
    @ObservationIgnored private var lastAttemptAt = Date.distantPast
    @ObservationIgnored private var rateLimitedAt = Date.distantPast

    public init(
        provider: any LimitProvider,
        consent: any ConsentStore,
        log: RedactingLog? = nil,
        pollInterval: TimeInterval = 300,
        now: @escaping () -> Date = Date.init
    ) {
        self.provider = provider
        self.consent = consent
        self.log = log
        self.backoff = PollBackoff(baseInterval: pollInterval)
        self.now = now
        self.state = consent.hasConsented() ? .loading : .needsConsent
    }

    /// Records the user's consent and loads immediately.
    public func grantConsent() async {
        consent.setConsented(true)
        await load(reason: .manual)
    }

    /// Loads repeatedly, sleeping until the next allowed fetch, until the task is cancelled.
    public func poll(
        sleep: (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) async {
        while !Task.isCancelled {
            await load()
            do {
                try await sleep(max(0, nextAllowedFetch.timeIntervalSince(now())))
            } catch {
                return
            }
        }
    }

    /// Fetches the limits into ``state``, unless consent, a refused Keychain or the throttle blocks it.
    public func load(reason: FetchReason = .scheduled) async {
        guard consent.hasConsented() else {
            state = .needsConsent
            return scheduleNextFetch(after: .terminal)
        }
        if state == .keychainDenied, reason != .manual {
            return scheduleNextFetch(after: .terminal)
        }
        guard !isLoading, now() >= earliestFetch(for: reason) else { return }
        isLoading = true
        defer { isLoading = false }

        lastAttemptAt = now()
        let outcome = await fetch()
        scheduleNextFetch(after: outcome)
        if case .rateLimited = outcome {
            rateLimitedUntil = nextAllowedFetch
            rateLimitedAt = now()
        } else {
            rateLimitedUntil = nil
        }
    }

    private func scheduleNextFetch(after outcome: PollOutcome) {
        nextAllowedFetch = now().addingTimeInterval(backoff.nextDelay(after: outcome))
    }

    /// The earliest time a fetch for `reason` may run.
    private func earliestFetch(for reason: FetchReason) -> Date {
        let limited = rateLimitedUntil ?? .distantPast
        switch reason {
        case .scheduled:
            return nextAllowedFetch
        case .popupOpened:
            return max(limited, lastAttemptAt.addingTimeInterval(Self.popupMinInterval))
        case .manual:
            return min(limited, rateLimitedAt.addingTimeInterval(Self.manualRateLimitCap))
        }
    }

    /// Asks the provider for the limits and maps the result into ``state``.
    private func fetch() async -> PollOutcome {
        do {
            let limits = try await provider.currentLimits()
            lastLoaded = limits
            state = .loaded(limits)
            log?.info("usage fetch ok")
            return .success
        } catch {
            return show(error as? LimitError ?? .requestFailed("Couldn't load usage"))
        }
    }

    /// Shows the error, or the last good reading when the error is temporary.
    private func show(_ error: LimitError) -> PollOutcome {
        let lastReading = lastLoaded.map(LimitState.loaded)
        switch error {
        case .notSignedIn: state = .notSignedIn
        case .needsReauth: state = .needsReauth
        case .keychainDenied: state = .keychainDenied
        case .rateLimited(let retryAfter):
            state = lastReading ?? .loading
            log?.info(
                "usage fetch rate-limited (429), retryAfter=\(retryAfter?.description ?? "nil")")
            return .rateLimited(retryAfter: retryAfter)
        case .requestFailed(let message):
            state = lastReading ?? .failed(message)
            log?.error("usage fetch failed: \(message)")
            return .transientFailure
        }
        log?.info("usage fetch: \(error)")
        return .terminal
    }
}

/// Formats the time until a reset, e.g. "2h 13m", "47m", "now", or "—" when unknown.
public func resetCountdown(to resetsAt: Date?, now: Date = Date()) -> String {
    guard let resetsAt else { return "—" }
    let remaining = resetsAt.timeIntervalSince(now)
    if remaining <= 0 { return "now" }
    let (hours, minutes) = Int(remaining / 60).quotientAndRemainder(dividingBy: 60)
    return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
}

/// Formats a reset as a day and local time, e.g. "Mon at 11:00 AM", or "—" when unknown.
public func resetDayTime(
    to resetsAt: Date?, now: Date = Date(), calendar: Calendar = .current
) -> String {
    guard let resetsAt else { return "—" }
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
    let day =
        if calendar.isDate(resetsAt, inSameDayAs: now) {
            "today"
        } else if calendar.isDate(resetsAt, inSameDayAs: tomorrow) {
            "tomorrow"
        } else {
            resetsAt.formatted(.dateTime.weekday(.abbreviated))
        }
    return "\(day) at \(resetsAt.formatted(date: .omitted, time: .shortened))"
}
