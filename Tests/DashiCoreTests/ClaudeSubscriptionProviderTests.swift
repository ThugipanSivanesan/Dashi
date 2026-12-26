import Security
import XCTest

@testable import DashiCore

private func token(_ value: String?, expiresAt: Date? = nil) -> ClaudeOAuthToken? {
    value.map { ClaudeOAuthToken(accessToken: Secret($0), expiresAt: expiresAt) }
}

/// Builds a provider over the reader whose transport answers the scripted statuses.
private func provider(
    _ credentials: @escaping TokenReader<ClaudeOAuthToken>, _ statuses: Script<Int>,
    requests: Box<[URLRequest]> = Box([])
) -> ClaudeSubscriptionProvider {
    ClaudeSubscriptionProvider(
        credentials: credentials,
        transport: stubTransport(
            statuses, body: #"{"five_hour":{"utilization":10}}"#, requests: requests),
        now: { providerEpoch })
}

final class ClaudeSubscriptionProviderTests: XCTestCase {
    /// Reads once over three fetches while the token is valid, and on every fetch once it expires.
    func testCachesTheTokenUntilItsExpiry() async throws {
        let rows: [(Date?, Int)] = [
            (nil, 1), (providerEpoch + 60, 1), (providerEpoch, 3), (providerEpoch - 60, 3),
        ]
        for (expiresAt, reads) in rows {
            let tokens = Script(token("fake-a", expiresAt: expiresAt))
            let provider = provider({ tokens.next() }, Script(200))
            for _ in 0..<3 { _ = try await provider.currentLimits() }
            XCTAssertEqual(tokens.calls, reads, "expiry \(String(describing: expiresAt))")
        }
    }

    /// Maps a failed read to its error, then reads again on the next fetch.
    func testMapsAndDoesNotCacheAFailedRead() async throws {
        let rows: [(CredentialsError?, LimitError)] = [
            (.keychain(errSecUserCanceled), .keychainDenied),
            (.keychain(errSecAuthFailed), .keychainDenied),
            (
                .keychain(errSecInteractionNotAllowed),
                .requestFailed("credentials: keychain(-25308)")
            ),
            (nil, .notSignedIn),
        ]
        for (failure, expected) in rows {
            let reads = Script<Result<ClaudeOAuthToken?, any Error>>(
                failure.map { .failure($0) } ?? .success(nil), .success(token("fake-a")))
            let requests = Box<[URLRequest]>([])
            let provider = provider({ try reads.next().get() }, Script(200), requests: requests)
            let error = await currentLimitsError(provider)
            XCTAssertEqual(error, expected, "\(String(describing: failure))")
            _ = try await provider.currentLimits()
            XCTAssertEqual(reads.calls, 2, "\(String(describing: failure))")
            XCTAssertEqual(requests.value.count, 1, "\(String(describing: failure))")
        }
    }

    /// Rereads once when a cached token gets a 401 and retries only with a different token.
    func testRereadsOnceWhenACachedTokenIsRejected() async {
        await assertFetches(
            Script("a", "b"), Script(200, 401, 200), [nil, nil], reads: 2, sent: "aab")
        await assertFetches(
            Script("a"), Script(200, 401), [nil, .needsReauth], reads: 2, sent: "aa")
        await assertFetches(
            Script("a", nil), Script(200, 401), [nil, .notSignedIn], reads: 2, sent: "aa")
        await assertFetches(
            Script("a", "b", "c"), Script(200, 401, 401, 200), [nil, .needsReauth, nil], reads: 3,
            sent: "aabc")
        await assertFetches(Script("a", "b"), Script(401, 200), [.needsReauth], reads: 1, sent: "a")
    }

    /// Fetches once per expected result, then checks the reads and the Bearer tokens sent.
    private func assertFetches(
        _ tokens: Script<String?>, _ statuses: Script<Int>, _ errors: [LimitError?], reads: Int,
        sent: String, line: UInt = #line
    ) async {
        let requests = Box<[URLRequest]>([])
        let provider = provider({ token(tokens.next()) }, statuses, requests: requests)
        for (index, expected) in errors.enumerated() {
            let error = await currentLimitsError(provider)
            XCTAssertEqual(error, expected, "fetch \(index)", line: line)
        }
        XCTAssertEqual(tokens.calls, reads, "reads", line: line)
        XCTAssertEqual(
            requests.value.map { $0.value(forHTTPHeaderField: "Authorization") },
            sent.map { "Bearer \($0)" }, line: line)
    }

    /// Decodes each payload into the expected windows, dropping only bad `limits` entries.
    func testDecodesWindows() throws {
        let session =
            #"{"kind":"session","group":"session","percent":12,"resets_at":null,"scope":null}"#
        let weekly = #"{"kind":"weekly_all","group":"weekly","percent":47,"scope":null}"#
        let scoped =
            #"{"kind":"weekly_scoped","percent":83,"scope":{"model":{"display_name":"Fable"}}}"#
        let legacy = #"""
            "five_hour":{"utilization":73,"resets_at":null,"limit_dollars":null},
            "seven_day":{"utilization":41.5,"resets_at":null},"member_dashboard_available":false
            """#
        let all = [
            "session 5-hour 12.0 nil", "weekly Weekly 47.0 nil", "weeklyScoped Fable 83.0 nil",
        ]
        let legacyWindows = ["session 5-hour 73.0 nil", "weekly Weekly 41.5 nil"]
        let dropped = [
            #"{"kind":"monthly_all","percent":9,"scope":null}"#, #"{"group":"weekly","percent":9}"#,
            #"{"kind":"weekly_scoped","percent":83,"scope":null}"#,
            #"{"kind":"weekly_scoped","percent":83,"scope":{"model":{"display_name":null}}}"#,
            #"{"kind":"weekly_all","percent":"12","scope":null}"#,
            #"{"kind":"weekly_all","percent":9,"scope":"fable"}"#, "null", #""weekly_all""#, "9",
        ]
        let resets: [(String, String)] = [
            ("2026-06-29T11:00:00Z", "1782730800"), ("2026-06-29T11:00:00.500Z", "1782730800"),
            ("2026-06-29T11:00:00.968660+00:00", "1782730800"),
            ("2026-06-29T13:00:00+02:00", "1782730800"),
            ("not a date", "nil"),
        ]
        let rows: [(json: String, windows: [String])] =
            [
                (#"{"limits":[\#(session),\#(weekly),\#(scoped)]}"#, all),
                (#"{\#(legacy),"limits":[\#(session),\#(weekly),\#(scoped)]}"#, all),
                (#"{"limits":[\#(session),\#(weekly)]}"#, Array(all.prefix(2))),
                (#"{"limits":[\#(scoped),\#(weekly)]}"#, [all[2], all[1]]),
                ("{\(legacy)}", legacyWindows), (#"{\#(legacy),"limits":[]}"#, legacyWindows),
                (#"{\#(legacy),"limits":{"session":{"percent":12}}}"#, legacyWindows),
                (#"{"five_hour":{"utilization":73}}"#, ["session 5-hour 73.0 nil"]), ("{}", []),
            ] + dropped.map { (#"{"limits":[\#(session),\#($0)]}"#, [all[0]]) }
            + resets.flatMap { raw, reset in
                [
                    #"{"five_hour":{"utilization":1,"resets_at":"\#(raw)"}}"#,
                    #"{"limits":[{"kind":"session","percent":1,"resets_at":"\#(raw)"}]}"#,
                ].map { ($0, ["session 5-hour 1.0 \(reset)"]) }
            }
        for row in rows {
            let limits = try ClaudeSubscriptionProvider.decodeUsage(
                Data(row.json.utf8), fetchedAt: providerEpoch)
            XCTAssertEqual(windowSummary(limits), row.windows, row.json)
            XCTAssertEqual(limits.fetchedAt, providerEpoch, row.json)
        }
    }
}

@MainActor
final class KeychainDenialTests: XCTestCase {
    /// Steps a view model through a denial, blocked reloads, a granted manual retry and a later denial.
    func testDenialBlocksAutomaticReadsUntilAManualRetry() async {
        let clock = Box(providerEpoch)
        let granted = Box<String?>(nil)
        let reads = Box(0)
        let requests = Box<[URLRequest]>([])
        let provider = provider(
            {
                reads.update { $0 += 1 }
                guard granted.value != nil else {
                    throw CredentialsError.keychain(errSecUserCanceled)
                }
                return token(granted.value, expiresAt: providerEpoch)
            }, Script(200), requests: requests)
        let viewModel = LimitViewModel(
            provider: provider, consent: InMemoryConsentStore(true), now: { clock.value })

        for (step, reason) in [
            (0.0, FetchReason.scheduled), (2000, .scheduled), (2000, .scheduled),
            (120, .popupOpened),
        ] {
            clock.update { $0 += step }
            await viewModel.load(reason: reason)
            XCTAssertEqual(viewModel.state, .keychainDenied, "\(reason) after \(step) s")
        }
        XCTAssertEqual(reads.value, 1)
        XCTAssertTrue(requests.value.isEmpty)

        granted.update { $0 = "fake" }
        clock.update { $0 += 120 }
        await viewModel.load(reason: .manual)
        XCTAssertEqual(reads.value, 2)
        guard case .loaded = viewModel.state else {
            return XCTFail("not loaded: \(viewModel.state)")
        }

        granted.update { $0 = nil }
        clock.update { $0 += 2000 }
        await viewModel.load(reason: .scheduled)
        XCTAssertEqual(reads.value, 3)
        XCTAssertEqual(viewModel.state, .keychainDenied)
    }
}
