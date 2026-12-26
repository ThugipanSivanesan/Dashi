import XCTest

@testable import DashiCore

private typealias Step = Result<SubscriptionLimits, any Error>

private struct ScriptedProvider: LimitProvider {
    let script: Script<Step>
    func currentLimits() async throws -> SubscriptionLimits { try script.next().get() }
}

private struct UnknownError: Error {}

private func fail(_ error: LimitError) -> Step { .failure(error) }

private struct FetchCase {
    let name: String, result: Step, state: LimitState, minDelay: TimeInterval
    init(_ name: String, _ result: Step, _ state: LimitState, _ minDelay: TimeInterval) {
        (self.name, self.result, self.state, self.minDelay) = (name, result, state, minDelay)
    }
}

private struct Load {
    let wait: TimeInterval, reason: FetchReason, calls: Int
    init(_ wait: TimeInterval, _ reason: FetchReason, _ calls: Int) {
        (self.wait, self.reason, self.calls) = (wait, reason, calls)
    }
}

@MainActor
final class LimitViewModelTests: XCTestCase {
    private let clock = Box(Date(timeIntervalSince1970: 0))
    private let limits = SubscriptionLimits(
        fiveHour: RollingLimit(utilization: 50, resetsAt: nil),
        sevenDay: RollingLimit(utilization: 20, resetsAt: nil),
        fetchedAt: Date(timeIntervalSince1970: 0))

    private func model(
        _ script: Script<Step>, consent: any ConsentStore = InMemoryConsentStore(true),
        interval: TimeInterval = 600
    ) -> LimitViewModel {
        let clock = clock
        return LimitViewModel(
            provider: ScriptedProvider(script: script), consent: consent, pollInterval: interval,
            now: { clock.value })
    }

    private func wait(_ seconds: TimeInterval) {
        clock.update { $0 += seconds }
    }

    /// Runs poll() and records each requested sleep, throwing on lap `laps` to end the loop.
    private func pollDelays(_ viewModel: LimitViewModel, laps: Int = 1) async -> [TimeInterval] {
        var delays: [TimeInterval] = []
        await viewModel.poll { delay in
            delays.append(delay)
            if delays.count == laps { throw CancellationError() }
        }
        return delays
    }

    /// Maps each provider result to a state, a next poll delay and a rate-limit deadline.
    func testOneFetchMapsResultToStateAndDelay() async throws {
        let cases = [
            FetchCase("success", .success(limits), .loaded(limits), 60),
            FetchCase("not signed in", fail(.notSignedIn), .notSignedIn, 60),
            FetchCase("needs reauth", fail(.needsReauth), .needsReauth, 60),
            FetchCase("keychain denied", fail(.keychainDenied), .keychainDenied, 60),
            FetchCase("failed", fail(.requestFailed("nope")), .failed("nope"), 90),
            FetchCase(
                "unknown error", .failure(UnknownError()), .failed("Couldn't load usage"), 90),
            FetchCase("cold 429", fail(.rateLimited(retryAfter: nil)), .loading, 90),
            FetchCase("Retry-After", fail(.rateLimited(retryAfter: 3600)), .loading, 3600),
        ]
        for testCase in cases {
            let (name, minDelay) = (testCase.name, testCase.minDelay)
            let limited = testCase.state == .loading
            let script = Script(testCase.result)
            let viewModel = model(script, interval: 60)
            XCTAssertNil(viewModel.rateLimitedUntil, name)
            let delays = await pollDelays(viewModel)
            XCTAssertEqual(script.calls, 1, name)
            XCTAssertEqual(viewModel.state, testCase.state, name)
            let delay = try XCTUnwrap(delays.first, name)
            XCTAssertEqual(delay, minDelay * 1.05, accuracy: minDelay * 0.05 + 1e-9, name)
            XCTAssertEqual(viewModel.isRateLimited, limited, name)
            if limited {
                XCTAssertEqual(viewModel.rateLimitedUntil, clock.value + delay, name)
            }
        }
    }

    /// Keeps the last good reading through a 429 or a failure, but not through a Keychain denial.
    func testStaleReadingOverTemporaryErrors() async {
        let script = Script<Step>(
            fail(.rateLimited(retryAfter: 60)), .success(limits),
            fail(.rateLimited(retryAfter: 60)),
            fail(.requestFailed("down")), fail(.keychainDenied))
        let viewModel = model(script)
        let expected: [(LimitState, limited: Bool)] = [
            (.loading, true), (.loaded(limits), false), (.loaded(limits), true),
            (.loaded(limits), false), (.keychainDenied, false),
        ]
        for (index, (state, limited)) in expected.enumerated() {
            await viewModel.load()
            XCTAssertEqual(script.calls, index + 1, "step \(index)")
            XCTAssertEqual(viewModel.state, state, "step \(index)")
            XCTAssertEqual(viewModel.isRateLimited, limited, "step \(index)")
            wait(3600)
        }
    }

    /// Advances the clock and loads with each reason, checking the provider call count after each.
    func testThrottlePolicies() async {
        let cases: [String: (Script<Step>, [Load])] = [
            "scheduled waits out the interval, manual skips it": (
                Script(.success(limits)),
                [
                    Load(0, .scheduled, 1), Load(0, .scheduled, 1), Load(0, .manual, 2),
                    Load(700, .scheduled, 3),
                ]
            ),
            "popup skips the interval but not 60 s": (
                Script(.success(limits)),
                [
                    Load(0, .popupOpened, 1), Load(30, .popupOpened, 1), Load(40, .scheduled, 1),
                    Load(0, .popupOpened, 2),
                ]
            ),
            "popup waits out a rate limit": (
                Script(fail(.rateLimited(retryAfter: 300)), .success(limits)),
                [Load(0, .popupOpened, 1), Load(70, .popupOpened, 1), Load(300, .popupOpened, 2)]
            ),
            "manual waits out a rate limit for 60 s at most": (
                Script(fail(.rateLimited(retryAfter: 600)), .success(limits)),
                [
                    Load(0, .manual, 1), Load(0, .manual, 1), Load(30, .manual, 1),
                    Load(40, .scheduled, 1), Load(0, .manual, 2),
                ]
            ),
            "Keychain denial stops scheduled and popup, not manual": (
                Script(fail(.keychainDenied), .success(limits)),
                [
                    Load(0, .scheduled, 1), Load(2000, .scheduled, 1), Load(0, .popupOpened, 1),
                    Load(0, .manual, 2),
                ]
            ),
        ]
        for (name, (script, loads)) in cases {
            let viewModel = model(script)
            for (index, step) in loads.enumerated() {
                wait(step.wait)
                await viewModel.load(reason: step.reason)
                XCTAssertEqual(script.calls, step.calls, "\(name), step \(index)")
            }
        }
    }

    /// Blocks every fetch reason without consent, then loads at once when consent is granted.
    func testConsentGate() async {
        let store = InMemoryConsentStore(false)
        let script = Script<Step>(.success(limits))
        let viewModel = model(script, consent: store)
        XCTAssertEqual(viewModel.state, .needsConsent)
        for reason in [FetchReason.scheduled, .popupOpened, .manual] {
            await viewModel.load(reason: reason)
            XCTAssertEqual(viewModel.state, .needsConsent, "\(reason)")
        }
        XCTAssertEqual(script.calls, 0)
        wait(1)
        await viewModel.grantConsent()
        XCTAssertTrue(store.hasConsented())
        XCTAssertEqual(script.calls, 1)
        XCTAssertEqual(viewModel.state, .loaded(limits))
    }

    /// Polls without consent, expecting a full-interval sleep per lap and no provider call.
    func testPollSleepsWhileConsentIsOutstanding() async {
        let script = Script<Step>(.success(limits))
        let viewModel = model(script, consent: InMemoryConsentStore(false))
        let delays = await pollDelays(viewModel, laps: 2)
        XCTAssertTrue(delays.count == 2 && delays.allSatisfy((600...660).contains), "\(delays)")
        XCTAssertEqual(script.calls, 0)
        XCTAssertEqual(viewModel.state, .needsConsent)
    }
}

final class ResetFormatTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    /// Formats countdowns for hours, minutes, the past and an unknown reset.
    func testResetCountdown() {
        let cases: [(TimeInterval?, String)] = [
            (2 * 3600 + 13 * 60, "2h 13m"), (47 * 60, "47m"), (-60, "now"), (nil, "—"),
        ]
        for (offset, expected) in cases {
            let resetsAt = offset.map(now.addingTimeInterval)
            XCTAssertEqual(
                resetCountdown(to: resetsAt, now: now), expected, "\(String(describing: offset))")
        }
    }

    /// Formats a reset as today, tomorrow, a weekday, or a dash when unknown.
    func testResetDayTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let format = { (offset: TimeInterval) in
            resetDayTime(to: self.now.addingTimeInterval(offset), now: self.now, calendar: calendar)
        }
        XCTAssertEqual(resetDayTime(to: nil, now: now, calendar: calendar), "—")
        XCTAssertTrue(format(3 * 3600).hasPrefix("today at "), format(3 * 3600))
        XCTAssertTrue(format(28 * 3600).hasPrefix("tomorrow at "), format(28 * 3600))
        let weekday = format(4 * 24 * 3600)
        XCTAssertFalse(weekday.hasPrefix("today") || weekday.hasPrefix("tomorrow"), weekday)
        XCTAssertTrue(weekday.contains(" at "), weekday)
    }
}
