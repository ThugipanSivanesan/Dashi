import Foundation

/// The outcome of one poll attempt, as the scheduler sees it.
enum PollOutcome: Sendable, Equatable {
    case success
    case rateLimited(retryAfter: TimeInterval?)
    case transientFailure
    /// A state that only the user can clear, such as a missing sign-in.
    case terminal
}

/// Decides how long to wait before the next poll.
struct PollBackoff: Sendable {
    /// Floor for every delay after a failure, also when the server sends `Retry-After: 0`.
    static let minInterval: TimeInterval = 90
    /// Cap for the exponential backoff, but not for a server's `Retry-After`.
    static let maxInterval: TimeInterval = 1800
    static let jitterFraction = 0.1

    let baseInterval: TimeInterval
    private var consecutiveFailures = 0

    init(baseInterval: TimeInterval) {
        self.baseInterval = max(1, baseInterval)
    }

    /// Records `outcome` and returns the seconds to wait, plus up to 10% jitter.
    mutating func nextDelay(
        after outcome: PollOutcome, randomUnit: () -> Double = { .random(in: 0...1) }
    ) -> TimeInterval {
        let delay: TimeInterval
        switch outcome {
        case .success, .terminal:
            consecutiveFailures = 0
            delay = baseInterval
        case .rateLimited(let retryAfter?):
            consecutiveFailures += 1
            delay = max(Self.minInterval, retryAfter)
        case .rateLimited(nil), .transientFailure:
            consecutiveFailures += 1
            let doubled = baseInterval * pow(2, Double(min(consecutiveFailures - 1, 16)))
            delay = min(Self.maxInterval, max(Self.minInterval, doubled))
        }
        return delay * (1 + Self.jitterFraction * randomUnit())
    }
}
